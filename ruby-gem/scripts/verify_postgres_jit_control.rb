# Verifies ApiMaker::PostgresJitControl against a real PostgreSQL server.
#
# The committed specs in spec/api_maker/postgres_jit_control_spec.rb run on the
# SQLite dummy app and pin the adapter-independent contract. This script proves
# the PostgreSQL behavior end to end: the count runs with `jit = off`, the
# previous value is restored on success and on error, an enclosing transaction
# keeps its own setting, pooled connections never see the setting leak, and the
# count still plans with jit off when the adapter's prepared-statement cache is
# enabled.
#
# Usage (needs the pg gem in the bundle; point it at a database you can spare -
# the script creates and drops its own probe table):
#
#   JIT_VERIFY_DB_URL=postgresql://user:pass@host:5432/database \
#     bundle exec ruby scripts/verify_postgres_jit_control.rb
#
# The control is loaded directly from the gem's source, so the script also runs
# outside a booted Rails app. In a consuming app the same constants are already
# available through the engine's autoload.
require "active_record"
require "pg"

module ApiMaker; end
require_relative "../lib/api_maker/configuration"
require_relative "../lib/api_maker/postgres_jit_control"
require_relative "../app/services/api_maker/connection_database_kind"

db_url = ENV.fetch("JIT_VERIFY_DB_URL", nil)
abort "Set JIT_VERIFY_DB_URL to a PostgreSQL connection URL." if db_url.to_s.empty?

handler = ActiveRecord::ConnectionAdapters::ConnectionHandler.new
handler.establish_connection({url: db_url, pool: 2})

# The probe models stay on ActiveRecord::Base because the script also runs
# outside a booted Rails app, where ApplicationRecord does not exist.
# rubocop:disable Rails/ApplicationRecord
probe = Class.new(ActiveRecord::Base)
# rubocop:enable Rails/ApplicationRecord
probe.define_singleton_method(:connection_handler) { handler }
probe.table_name = "api_maker_jit_probe"

connection = probe.connection
original_jit = connection.select_value("SHOW jit")
puts "Server jit setting: #{original_jit.inspect}"

begin
  connection.execute("DROP TABLE IF EXISTS #{probe.table_name}")
  connection.execute("CREATE TABLE #{probe.table_name} (id serial primary key, tenant_id integer NOT NULL, name text NOT NULL)")
  connection.execute("INSERT INTO #{probe.table_name} (tenant_id, name) SELECT 1, 'row ' || g FROM generate_series(1, 10) AS g")

  relation = probe.where(tenant_id: 1)
  ApiMaker::Configuration.current.postgres_jit_off_models << probe

  # Record the server's jit value while each COUNT statement runs - the
  # subscriber callback fires inside the count's transaction, and the payload
  # names the connection that executes the statement.
  jit_during_counts = []
  subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |_name, _start, _finish, _id, payload|
    jit_during_counts << payload[:connection].select_value("SHOW jit") if payload[:sql].match?(/COUNT\(/i)
  end

  begin
    # 1. Count contract: the control returns the same count result.
    result = ApiMaker::PostgresJitControl.within_count(relation) { relation.count }
    abort "FAIL count contract: expected 10, got #{result.inspect}" unless result == 10

    # 2. The count SQL ran with jit off.
    abort "FAIL no COUNT SQL was observed" if jit_during_counts.empty?
    abort "FAIL jit was not off during the count: #{jit_during_counts.inspect}" unless jit_during_counts.all?("off")

    # 3. The previous value is restored on success.
    current = connection.select_value("SHOW jit")
    abort "FAIL jit not restored after success: #{current.inspect} (expected #{original_jit.inspect})" unless current == original_jit

    # 4. The previous value is restored on error.
    begin
      ApiMaker::PostgresJitControl.with_jit_off(connection) { raise "count failed" }
      abort "FAIL the block's error did not propagate"
    rescue RuntimeError => e
      abort "FAIL wrong error propagated: #{e.message}" unless e.message == "count failed"
    end
    current = connection.select_value("SHOW jit")
    abort "FAIL jit not restored after error: #{current.inspect} (expected #{original_jit.inspect})" unless current == original_jit

    # 5. An enclosing transaction keeps its own setting.
    connection.transaction do
      connection.execute("SET LOCAL jit = on")
      ApiMaker::PostgresJitControl.within_count(relation) { relation.count }
      inner = connection.select_value("SHOW jit")
      abort "FAIL enclosing transaction setting leaked: #{inner.inspect} (expected \"on\")" unless inner == "on"
    end

    # 6. No leakage onto pooled connections: after the counts ran and the
    #    thread released its connection, every connection in the pool shows
    #    the server's original value.
    handler.clear_active_connections!
    pool_values = probe.connection_pool.connections.map { |conn| conn.select_value("SHOW jit") }
    abort "FAIL pooled connections leaked the setting: #{pool_values.inspect}" unless pool_values.all?(original_jit)

    # 7. Prepared statements: with the adapter's prepared-statement cache
    #    enabled, the count still runs correctly and observes jit off - the
    #    control bypasses cached plans for its own count.
    prepared_handler = ActiveRecord::ConnectionAdapters::ConnectionHandler.new
    prepared_handler.establish_connection({url: db_url, pool: 1, prepared_statements: true})
    # rubocop:disable Rails/ApplicationRecord -- see the probe model above
    prepared_probe = Class.new(ActiveRecord::Base)
    # rubocop:enable Rails/ApplicationRecord
    prepared_probe.define_singleton_method(:connection_handler) { prepared_handler }
    prepared_probe.table_name = probe.table_name

    jit_before = jit_during_counts.length
    prepared_result = ApiMaker::PostgresJitControl.with_jit_off(prepared_probe.connection) { prepared_probe.where(tenant_id: 1).count }
    abort "FAIL prepared-mode count: expected 10, got #{prepared_result.inspect}" unless prepared_result == 10
    prepared_values = jit_during_counts[jit_before..]
    abort "FAIL no COUNT SQL was observed in prepared mode" if prepared_values.empty?
    abort "FAIL jit was not off during the prepared-mode count: #{prepared_values.inspect}" unless prepared_values.all?("off")

    puts "PASS count contract, jit off during the count, restoration on success and error, transaction scoping, no pool leakage, prepared-mode count"
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end
ensure
  begin
    connection.execute("DROP TABLE IF EXISTS #{probe.table_name}")
  rescue StandardError
    nil
  end
end
