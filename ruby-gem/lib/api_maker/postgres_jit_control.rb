module ApiMaker::PostgresJitControl
  # PostgreSQL's `jit` setting controls just-in-time compilation of query
  # plans. For collection counts that carry many authorization EXISTS
  # predicates, compilation can dominate the execution time - measured at
  # about 94% of the runtime of Nemoa's contacts count in production. Running
  # the same count with JIT off removed the compilation entirely (1,607 ms
  # with 170 compiled functions versus 0.422 ms on the same fixture).
  #
  # The control is opt-in and scoped to a model/resource or a count relation:
  #
  #   ApiMaker::Configuration.configure do |config|
  #     config.postgres_jit_off_models << Contact  # model/resource scope
  #   end
  #
  #   Contact.where(...).extending(ApiMaker::PostgresJitControl::Counts)  # relation scope
  #
  # While a count runs, `SET LOCAL jit = off` applies within the connection's
  # current transaction - a savepoint inside an outer transaction, or a new
  # transaction when none is open - and the previous value is restored before
  # the block returns or raises, so pooled connections never see the setting
  # leak. Page fetches keep their existing execution path; only counts are
  # affected.
  #
  # On adapters that are not PostgreSQL, or on PostgreSQL versions without the
  # `jit` setting (< 13), counts run unchanged.
  module Counts
    # Relation extension for per-relation opt-in. Counts on the extended
    # relation plan with JIT off wherever they execute; everything else on the
    # relation (page fetches, mutations) is untouched.
    def calculate(operation, column_name)
      return super unless operation.to_s == "count"

      ApiMaker::PostgresJitControl.with_jit_off(connection) { super }
    end
  end

  # Runs the block for a count on the query's connection with JIT off when the
  # relation is opted in (model/resource scope via configuration, or relation
  # scope via extending). Otherwise it runs the block without touching the
  # connection.
  def self.within_count(query, &)
    return yield unless enabled_for?(query)

    with_jit_off(query.klass.connection, &)
  end

  # The transaction-scoped mechanism: `SET LOCAL jit = off` for the duration
  # of the block, with the previous value restored on both success and error.
  def self.with_jit_off(connection, &)
    return yield unless ApiMaker::ConnectionDatabaseKind.for(connection) == :postgres

    # PostgreSQL < 13 has no `jit` setting and raises on `SHOW jit`.
    previous_jit = jit_setting(connection)
    return yield if previous_jit.nil?

    connection.transaction(requires_new: true) do
      connection.execute("SET LOCAL jit = off")

      begin
        # Plan the count fresh under the local setting, even when a prepared
        # statement cached a generic plan with JIT on.
        connection.unprepared_statement(&)
      ensure
        connection.execute("SET LOCAL jit = #{connection.quote(previous_jit)}")
      end
    end
  end

  def self.enabled_for?(query)
    configured_model_classes.include?(query.klass) || relation_opted_in?(query)
  end

  # Model/resource scope: the configured model and resource classes (or their
  # class-name strings) whose counts run with JIT off.
  def self.configured_model_classes
    ApiMaker::Configuration.current.postgres_jit_off_models.filter_map do |entry|
      model_class_for(entry)
    end.uniq
  end

  def self.model_class_for(entry)
    klass = entry.is_a?(String) ? entry.safe_constantize : entry
    return nil if klass.nil?

    # Resource classes carry their model class; model classes are their own.
    klass.respond_to?(:model_class) ? klass.model_class : klass
  end

  # Relation scope: the relation was extended with the Counts module. The
  # extension survives the relation transformations the loader applies
  # (except, where, group, distinct, ransack), so it is still visible on the
  # count relation.
  def self.relation_opted_in?(query)
    query.respond_to?(:extensions) && query.extensions&.include?(Counts)
  end

  # The server's current `jit` value. nil when the server has no such setting
  # (PostgreSQL < 13 raises on `SHOW jit`).
  def self.jit_setting(connection)
    connection.select_value("SHOW jit")
  rescue ActiveRecord::StatementInvalid
    nil
  end
end
