class ApiMaker::AssociationSubqueryGrant
  def initialize(model:, association:, matching:, conditions:)
    @model = model
    @association = association.to_sym
    @matching = matching
    @conditions = conditions
    @reflection = model.reflect_on_association(@association)

    validate_association!
    validate_conditions!(model, conditions)
    validate_conditions!(@reflection.klass, matching)
    raise ArgumentError, "Specify at least one associated column to match" if matching.empty?
  end

  def hash_conditions
    @conditions.merge(@association => @matching)
  end

  def sql
    related_keys = @reflection.klass.where(@matching).select(@reflection.foreign_key)
    predicate = @model.unscoped.where(@conditions).where(@model.primary_key => related_keys).where_clause.ast

    @model.connection_pool.with_connection do |connection|
      collector = Arel::Collectors::SubstituteBinds.new(connection, Arel::Collectors::SQLString.new)
      connection.visitor.compile(predicate, collector)
    end
  end

private

  def validate_association!
    reflection = @reflection
    return if reflection&.macro == :has_many && !reflection.through_reflection? && !reflection.scope &&
      !reflection.type && reflection.foreign_key.is_a?(String) && @model.primary_key.is_a?(String) &&
      reflection.active_record_primary_key == @model.primary_key && !reflection.klass.default_scopes?

    raise ArgumentError, "Expected an unscoped, direct has_many association using the model's primary key"
  end

  def validate_conditions!(model, conditions)
    valid = conditions.is_a?(Hash) && conditions.all? do |column, value|
      model.columns_hash.key?(column.to_s) && !value.nil? && Array.wrap(value).all? { |item| scalar?(item) }
    end

    raise ArgumentError, "Expected column conditions with scalar values or arrays of scalar values" unless valid
  end

  def scalar?(value)
    value.is_a?(String) || value.is_a?(Numeric) || value == true || value == false
  end
end
