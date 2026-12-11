require "rails_helper"

# The PostgreSQL JIT control for collection counts. The dummy app runs on
# SQLite, so these specs pin the parts of the contract that are
# adapter-independent: the opt-in scopes, the untouched count results and SQL
# on adapters without the `jit` setting, and the transaction-scoped statement
# sequence (restore on success and error) against a recording connection. The
# PostgreSQL behavior itself - `jit = off` during the count, restoration, no
# leakage onto pooled connections - is verified against a real server with
# `scripts/verify_postgres_jit_control.rb`.
describe ApiMaker::PostgresJitControl do
  let(:user) { create :user }
  let(:account) { create :account }
  let(:project) { create :project, account: }
  let!(:task) { create :task, project:, user: }
  let!(:another_task) { create :task, user: }
  let(:ability) { ApiMaker::Ability.new(api_maker_args: {current_user: user}) }
  let(:api_maker_args) { {current_user: user} }
  # rubocop:disable RSpec/VerifiedDoubles -- same controller double as index_command_spec.rb
  let(:controller) { double(api_maker_args:, current_ability: ability, current_user: user) }
  # rubocop:enable RSpec/VerifiedDoubles

  around do |example|
    previous_models = ApiMaker::Configuration.current.postgres_jit_off_models.dup
    # The kind cache is keyed by connection object ids - reset it so a freed
    # fake connection can never inherit another example's classification.
    ApiMaker::ConnectionDatabaseKind.reset_cache!

    begin
      example.run
    ensure
      ApiMaker::Configuration.current.postgres_jit_off_models = previous_models
      ApiMaker::ConnectionDatabaseKind.reset_cache!
    end
  end

  def run_index_command(args)
    helper = ApiMaker::CommandSpecHelper.new(
      collection: Task.accessible_by(ability),
      command: ApiMaker::IndexCommand,
      controller:
    )

    command = helper.add_command(args:)
    helper.execute!

    command.result
  end

  def executed_sql
    executed = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _start, _finish, _id, payload|
      executed << payload[:sql]
    end

    yield

    ActiveSupport::Notifications.unsubscribe(subscriber)
    executed
  end

  describe "scope detection" do
    it "detects configured model classes" do
      ApiMaker::Configuration.current.postgres_jit_off_models << Task

      expect(described_class.enabled_for?(Task.all)).to be true
      expect(described_class.enabled_for?(Project.all)).to be false
    end

    it "detects configured class-name strings" do
      ApiMaker::Configuration.current.postgres_jit_off_models << "Task"

      expect(described_class.enabled_for?(Task.all)).to be true
    end

    it "detects configured resource classes through their model class" do
      # rubocop:disable RSpec/VerifiedDoubles -- resource doubles stand in for the app's resource tree
      resource = double(model_class: Task)
      # rubocop:enable RSpec/VerifiedDoubles
      ApiMaker::Configuration.current.postgres_jit_off_models << resource

      expect(described_class.configured_model_classes).to eq [Task]
      expect(described_class.enabled_for?(Task.all)).to be true
    end

    it "ignores class-name strings without a constant" do
      ApiMaker::Configuration.current.postgres_jit_off_models << "NoSuchModel"

      expect(described_class.configured_model_classes).to eq []
      expect(described_class.enabled_for?(Task.all)).to be false
    end

    it "detects relations extended with the Counts module" do
      relation = Task.extending(described_class::Counts)

      expect(described_class.enabled_for?(relation)).to be true
      expect(described_class.enabled_for?(Task.all)).to be false
    end

    it "keeps the relation opt-in visible through the loader's transformations" do
      relation = Task.extending(described_class::Counts)

      expect(described_class.enabled_for?(relation.except(:order))).to be true
      expect(described_class.enabled_for?(relation.where(name: task.name))).to be true
      expect(described_class.enabled_for?(relation.group(:name))).to be true
      expect(described_class.enabled_for?(relation.distinct)).to be true
      expect(described_class.enabled_for?(relation.ransack(name_eq: task.name).result)).to be true
    end
  end

  describe "on adapters without the jit setting" do
    it "runs explicit counts unchanged and without jit statements" do
      ApiMaker::Configuration.current.postgres_jit_off_models << Task

      result = nil
      sql = executed_sql { result = run_index_command(count: true) }

      expect(result).to eq(count: 2)
      expect(sql.grep(/jit/i)).to be_empty
    end

    it "runs pagination counts unchanged and without jit statements" do
      ApiMaker::Configuration.current.postgres_jit_off_models << Task

      result = nil
      sql = executed_sql { result = run_index_command(page: 1) }

      expect(result.dig(:meta, :count)).to eq 2
      expect(result.dig(:meta, :totalCount)).to eq 2
      expect(result.dig(:meta, :totalPages)).to eq 1
      expect(result.dig(:collection, "data", "tasks")).to contain_exactly task.id, another_task.id
      expect(sql.grep(/jit/i)).to be_empty
    end

    it "runs relation-scoped counts unchanged and without jit statements" do
      relation = Task.accessible_by(ability).extending(described_class::Counts)

      result = nil
      sql = executed_sql do
        result = ApiMaker::CollectionLoader.execute!(
          ability:,
          api_maker_args:,
          collection: relation,
          params: {count: true}
        )
      end

      expect(result).to eq(count: 2)
      expect(sql.grep(/jit/i)).to be_empty
    end

    it "keeps the count results identical with and without the control" do
      baseline = run_index_command(page: 1)

      ApiMaker::Configuration.current.postgres_jit_off_models << Task

      expect(run_index_command(page: 1)).to eq baseline
      expect(run_index_command(count: true)).to eq(count: 2)
    end
  end

  describe "the statement sequence on PostgreSQL connections" do
    it "turns jit off for the count and restores the previous value" do
      connection = JitControlFakeConnection.new(jit: "on")

      result = described_class.with_jit_off(connection) { :counted }

      expect(result).to eq :counted
      expect(connection.statements).to eq [
        "SHOW jit",
        "SET LOCAL jit = off",
        "SET LOCAL jit = 'on'"
      ]
      expect(connection.transaction_options).to eq(requires_new: true)
    end

    it "restores the previous value when the count raises" do
      connection = JitControlFakeConnection.new(jit: "trial")

      expect { described_class.with_jit_off(connection) { raise "count failed" } }.to raise_error("count failed")
      expect(connection.statements).to eq [
        "SHOW jit",
        "SET LOCAL jit = off",
        "SET LOCAL jit = 'trial'"
      ]
    end

    it "runs unchanged on connections without the jit setting" do
      connection = JitControlFakeConnection.new(missing_jit: true)

      result = described_class.with_jit_off(connection) { :counted }

      expect(result).to eq :counted
      expect(connection.statements).to eq ["SHOW jit"]
    end

    it "runs unchanged on non-PostgreSQL connections" do
      connection = JitControlFakeConnection.new(adapter_name: "SQLite")

      result = described_class.with_jit_off(connection) { :counted }

      expect(result).to eq :counted
      expect(connection.statements).to eq []
    end
  end
end
