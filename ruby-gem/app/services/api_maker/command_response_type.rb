class ApiMaker::CommandResponseType < ApiMaker::ApplicationService
  # Framework plumbing that succeed! calls may carry — not part of the response payload.
  PLUMBING_KEYS = ["api_maker_args"].freeze

  attr_reader :collection_name, :command_name

  def initialize(collection_name:, command_name:)
    @collection_name = collection_name
    @command_name = command_name
  end

  # Returns the JSDoc object type for the command's succeed! payload (for example "{token: string}"),
  # or nil when the payload can't be inferred from the command's source. The frontend-model
  # generator then falls back to the generic TCommandResponse template.
  def perform
    succeed! declared_response_jsdoc_type || jsdoc_type
  end

private

  # Commands whose succeed! values can't be resolved from source — model instances, service
  # results — declare the payload's JSDoc type with the RESPONSE_JSDOC_TYPE constant. The
  # declaration wins over inference and applies to the declaring command only; it is not
  # inherited from superclasses.
  def declared_response_jsdoc_type
    constant = command_class.safe_constantize
    return nil unless constant
    return nil unless constant.const_defined?(:RESPONSE_JSDOC_TYPE, false)

    value = constant.const_get(:RESPONSE_JSDOC_TYPE, false)
    raise ArgumentError, "#{constant}::RESPONSE_JSDOC_TYPE must be a non-blank String" unless value.is_a?(String) && value.present?

    value
  end

  def jsdoc_type
    constant = command_class.safe_constantize
    return nil unless constant

    source_path = execute_source_path(constant)
    return nil unless source_path

    shapes = succeed_shapes_from_source(source_path)
    return nil if shapes.nil?

    shapes.uniq.map { |shape| object_type_string(shape) }.join(" | ")
  end

  def command_class
    "Commands::#{collection_name.underscore.camelize}::#{command_name.camelize}"
  end

  def execute_source_path(command_class)
    source_path, = command_class.instance_method(:execute!).source_location

    return nil unless source_path && File.exist?(source_path)

    source_path
  rescue NameError
    nil
  end

  def succeed_shapes_from_source(source_path)
    return nil unless defined?(RubyVM::AbstractSyntaxTree)

    ast = RubyVM::AbstractSyntaxTree.parse_file(source_path)
    succeed_call_arguments = collect_succeed_call_arguments(ast)

    return nil if succeed_call_arguments.empty?

    shapes = []

    succeed_call_arguments.each do |argument_node|
      hash_node = hash_node_for_argument(argument_node)
      return nil unless hash_node

      shape = shape_for_hash_node(hash_node)
      return nil unless shape

      shapes << shape
    end

    shapes
  rescue SyntaxError
    nil
  end

  def collect_succeed_call_arguments(node, result = [])
    return result unless node.is_a?(RubyVM::AbstractSyntaxTree::Node)

    if node.type == :FCALL && node.children[0] == :succeed!
      result << node.children[1]
    elsif node.type == :CALL && node.children[1] == :succeed!
      result << node.children[2]
    end

    node.children.each { |child| collect_succeed_call_arguments(child, result) }

    result
  end

  # Call arguments are wrapped in LIST nodes (with a trailing nil sentinel).
  def hash_node_for_argument(argument_node)
    return nil unless argument_node.is_a?(RubyVM::AbstractSyntaxTree::Node)
    return argument_node if argument_node.type == :HASH
    return nil unless argument_node.type == :LIST

    argument_node.children.compact.find do |child|
      child.is_a?(RubyVM::AbstractSyntaxTree::Node) && child.type == :HASH
    end
  end

  def shape_for_hash_node(hash_node)
    pair_nodes = hash_node.children.flat_map do |child|
      next [] unless child.is_a?(RubyVM::AbstractSyntaxTree::Node)

      if child.type == :LIST
        child.children.compact
      else
        [child]
      end
    end

    shape = {}

    pair_nodes.each_slice(2) do |key_node, value_node|
      key = symbol_key_for_node(key_node)
      return nil unless key

      next if PLUMBING_KEYS.include?(key)

      shape[key] = jsdoc_type_for_value(value_node)
    end

    shape
  end

  # Ruby 3.3 parses symbol hash keys as LIT nodes, Ruby 3.4 as SYM nodes.
  def symbol_key_for_node(node)
    return nil unless node.is_a?(RubyVM::AbstractSyntaxTree::Node)
    return nil unless [:LIT, :SYM].include?(node.type)

    value = node.children[0]
    value.is_a?(Symbol) ? value.to_s : nil
  end

  def jsdoc_type_for_value(node)
    return "unknown" unless node.is_a?(RubyVM::AbstractSyntaxTree::Node)

    # Ruby 3.3 wraps literal values in LIT nodes carrying their value; 3.4 uses typed nodes.
    return jsdoc_type_for_lit_node(node) if node.type == :LIT

    case node.type
    when :TRUE, :FALSE
      "boolean"
    when :STR
      "string"
    when :INTEGER, :FLOAT
      "number"
    when :NIL
      "null"
    when :HASH
      shape = shape_for_hash_node(node)
      shape ? object_type_string(shape) : "unknown"
    else
      "unknown"
    end
  end

  def jsdoc_type_for_lit_node(node)
    value = node.children[0]

    return "number" if value.is_a?(Numeric)
    return "string" if value.is_a?(String) || value.is_a?(Symbol)
    return "boolean" if value == true || value == false
    return "null" if value.nil?

    "unknown"
  end

  def object_type_string(shape)
    entries = shape.map { |key, type| "#{key}: #{type}" }.join(", ")

    "{#{entries}}"
  end
end
