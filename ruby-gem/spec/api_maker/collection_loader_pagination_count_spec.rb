require "rails_helper"

# Regression for the duplicated pagination COUNT. Every meta field that needs a
# total used to run its own COUNT(*) over the same collection, so one paginated
# index request executed the same count three times. On collections whose
# authorization scope is an OR of correlated EXISTS subqueries that triples the
# cost of a single page load.
describe "ApiMaker::CollectionLoader pagination count" do
  let(:ability) { ApiMaker::Ability.new(api_maker_args: {current_user: user}) }
  let(:api_maker_args) { {current_user: user} }
  # rubocop:disable RSpec/VerifiedDoubles -- same controller double as index_command_spec.rb
  let(:controller) { double(api_maker_args:, current_ability: ability, current_user: user) }
  # rubocop:enable RSpec/VerifiedDoubles
  let(:helper) do
    ApiMaker::CommandSpecHelper.new(
      collection: Task.accessible_by(ability),
      command: ApiMaker::IndexCommand,
      controller:
    )
  end

  let!(:user) { create :user }
  let!(:project) { create :project }
  let!(:task) { create :task, project:, user: }

  def execute_command(args)
    executed_sql = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _start, _finish, _id, payload|
      executed_sql << payload[:sql]
    end

    begin
      command = helper.add_command(args:)
      helper.execute!

      [command.result, executed_sql]
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end
  end

  it "runs a single COUNT for the whole pagination meta" do
    parsed, executed_sql = execute_command(page: 1)

    count_queries = executed_sql.grep(/COUNT\s*\(/i)
    expect(count_queries.length).to eq 1

    expect(parsed.dig(:meta, :count)).to eq 1
    expect(parsed.dig(:meta, :currentPage)).to eq 1
    expect(parsed.dig(:meta, :perPage)).to eq 30
    expect(parsed.dig(:meta, :totalCount)).to eq 1
    expect(parsed.dig(:meta, :totalPages)).to eq 1
  end

  it "counts distinct records rather than the joined rows" do
    account = create :account
    create(:account_marked_task, account:, task:)
    create(:account_marked_task, account:, task:)

    parsed, executed_sql = execute_command(
      distinct: true,
      page: 1,
      q: {account_marked_tasks_account_id_eq: account.id}
    )

    # The distinct collection holds one record, while the join produces two rows.
    expect(parsed.dig!(:collection, "data", "tasks")).to eq [task.id]
    expect(parsed.dig(:meta, :totalCount)).to eq 1
    expect(parsed.dig(:meta, :totalPages)).to eq 1

    count_queries = executed_sql.grep(/COUNT\s*\(/i)
    expect(count_queries.length).to eq 1
  end
end
