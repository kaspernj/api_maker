# Records the statements a JIT-controlled count executes against a connection,
# so specs can pin the statement sequence without a PostgreSQL server.
class JitControlFakeConnection
  attr_reader :adapter_name, :statements, :transaction_options

  def initialize(adapter_name: "PostgreSQL", jit: "on", missing_jit: false)
    @adapter_name = adapter_name
    @jit = jit
    @missing_jit = missing_jit
    @statements = []
    @transaction_options = nil
  end

  def pool
    nil
  end

  def select_value(sql)
    @statements << sql

    # PostgreSQL < 13 has no `jit` setting and raises here.
    raise ActiveRecord::StatementInvalid, "missing jit setting" if sql == "SHOW jit" && @missing_jit

    @jit
  end

  def execute(sql)
    @statements << sql

    return unless sql.start_with?("SET LOCAL")

    @jit = sql[/SET LOCAL jit = (.+)/, 1]&.delete("'")
  end

  def transaction(**options)
    @transaction_options = options

    yield
  end

  def unprepared_statement
    yield
  end

  def quote(value)
    "'#{value}'"
  end
end
