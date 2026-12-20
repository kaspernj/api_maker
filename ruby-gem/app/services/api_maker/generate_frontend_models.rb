class ApiMaker::GenerateFrontendModels < ApiMaker::ApplicationService # rubocop:disable Metrics/ClassLength
  FRONTEND_MODELS_PATHS_ENV_KEY = "API_MAKER_FRONTEND_MODELS_PATHS".freeze

  attr_reader :path

  def initialize(path: nil)
    @path = path
  end

  def perform
    models_paths.each do |models_path|
      FileUtils.mkdir_p(models_path)

      resources.each do |resource|
        model_content = ApiMaker::ModelContentGeneratorService.execute!(resource:)
        file_path = models_path.join("#{model_content.dig(:model_class_data, :nameDasherized)}.js")

        File.write(file_path, model_file_content(model_content:, resource:))
      end

      File.write(models_index_path(models_path), models_index_content)
      FileUtils.rm_f(legacy_base_model_types_path(models_path))
    end

    succeed!
  end

private

  def env_models_paths
    ENV.fetch(FRONTEND_MODELS_PATHS_ENV_KEY, "")
      .split(File::PATH_SEPARATOR)
      .map(&:strip)
      .compact_blank
      .uniq
  end

  def models_paths
    @models_paths ||= begin
      output_paths = env_models_paths
      output_paths = [path] if output_paths.blank? && path.present?
      output_paths = [Rails.root.join("app/javascript/models")] if output_paths.blank?
      output_paths.map { |output_path| Pathname(output_path) }
    end
  end

  def resources
    @resources ||= ApiMaker::ModelsFinderService.execute!
  end

  def models_index_path(models_path)
    models_path.join("../models.js").cleanpath
  end

  def legacy_base_model_types_path(models_path)
    models_path.join("api-maker-base-model-types.d.ts")
  end

  def models_index_content
    lines = []
    model_names = resources.map(&:short_name)

    resources.each do |resource|
      file_name = resource.short_name.underscore.dasherize
      lines << "import #{resource.short_name} from \"models/#{file_name}.js\""
    end

    lines << ""
    lines << "export {"
    model_names.each do |model_name|
      lines << "  #{model_name},"
    end
    lines << "}"
    lines << ""
    lines.join("\n")
  end

  def model_file_content(model_content:, resource:) # rubocop:disable Metrics/AbcSize
    model_class_name = resource.short_name
    attributes = model_content.fetch(:attributes)
    relationships = model_content.fetch(:relationships)
    collection_commands = model_content.fetch(:collection_commands)
    member_commands = model_content.fetch(:member_commands)
    model_class_data_json = JSON.pretty_generate(model_content.fetch(:model_class_data))

    lines = []
    lines << "// @ts-check"
    lines << ""
    lines << "import BaseModel from \"@kaspernj/api-maker/build/base-model.js\""
    if relationships.values.any? { |relationship| relationship[:type] == :has_many }
      lines << "import Collection from \"@kaspernj/api-maker/build/collection.js\""
    end
    lines.concat(relationship_import_lines(relationships:, model_class_name:))
    lines.concat(response_type_import_lines(model_content:, model_class_name:))
    lines << ""
    lines << %(/** @satisfies {import("@kaspernj/api-maker/build/base-model.js").ModelClassDataType} */)
    lines << "const modelClassData = #{model_class_data_json}"
    lines << ""
    lines << "/** Frontend model for #{model_class_name}. */"
    lines << "export default class #{model_class_name} extends BaseModel {"
    lines << "  /** @returns {typeof modelClassData} */"
    lines << "  static modelClassData() {"
    lines << "    return modelClassData"
    lines << "  }"
    lines.concat(attribute_method_lines(attributes, resource:))
    lines.concat(collection_command_lines(collection_commands, model_content))
    lines.concat(member_command_lines(member_commands, model_content))
    lines.concat(relationship_method_lines(relationships:, model_content:, model_class_name:))
    lines << "}"
    lines << ""

    lines.join("\n")
  end

  def resource_by_short_name
    @resource_by_short_name ||= resources.index_by(&:short_name)
  end

  def attribute_method_lines(attributes, resource:)
    attributes.values.flat_map do |attribute_data|
      attribute_name = attribute_data.fetch(:name).to_s
      method_name = js_method_name(attribute_name)
      has_method_name = js_method_name("has_#{attribute_name}")
      attribute_type = attribute_jsdoc_type(attribute_data, resource:)
      attribute_expression = "this.readAttributeUnderscore(\"#{attribute_name}\")"
      attribute_expression = "/** @type {#{attribute_type}} */ (#{attribute_expression})" if attribute_type != "any"

      [
        "",
        "  /** @returns {#{attribute_type}} */",
        "  #{method_name}() {",
        "    return #{attribute_expression}",
        "  }",
        "",
        "  /** @returns {boolean} */",
        "  #{has_method_name}() {",
        "    const value = this.#{method_name}()",
        "",
        "    return this._isPresent(value)",
        "  }"
      ]
    end
  end

  def collection_command_lines(collection_commands, model_content)
    collection_name = model_content.dig(:model_class_data, :collectionName)

    collection_commands.values.flat_map do |command|
      command_args = command.fetch(:args)
      command_name = command.fetch(:name).to_s
      method_name = js_method_name(command_name)
      command_args_lines = command_args_lines(command_args)
      merged_command_args_expression = merged_command_args_expression(command_args)
      response_type = ApiMaker::CommandResponseType.execute!(collection_name:, command_name:)
      response_jsdoc_type = response_type || "TCommandResponse"

      [
        "",
        "  /**",
        *(response_type ? [] : ["   * @template TCommandResponse"]),
        "   * @param {Record<string, any> | HTMLFormElement | FormData} args",
        "   * @param {Record<string, any>} [commandArgs]",
        "   * @returns {Promise<#{response_jsdoc_type}>}",
        "   */",
        "  static #{method_name}(args, commandArgs = {}) {",
        *command_args_lines,
        "    return /** @type {Promise<#{response_jsdoc_type}>} */ (BaseModel._callCollectionCommand(",
        "      {",
        "        args,",
        "        command: \"#{command_name}\",",
        "        collectionName: \"#{collection_name}\",",
        "        type: \"collection\"",
        "      },",
        "      #{merged_command_args_expression}",
        "    ))",
        "  }"
      ]
    end
  end

  def member_command_lines(member_commands, model_content)
    collection_name = model_content.dig(:model_class_data, :collectionName)

    member_commands.values.flat_map do |command|
      command_args = command.fetch(:args)
      command_name = command.fetch(:name).to_s
      method_name = js_method_name(command_name)
      command_args_lines = command_args_lines(command_args)
      merged_command_args_expression = merged_command_args_expression(command_args)
      response_type = ApiMaker::CommandResponseType.execute!(collection_name:, command_name:)
      response_jsdoc_type = response_type || "TCommandResponse"
      execution_type = "import(\"@kaspernj/api-maker/build/command-execution.js\").default<#{response_jsdoc_type}>"

      [
        "",
        "  /**",
        *(response_type ? [] : ["   * @template TCommandResponse"]),
        "   * @param {Record<string, any> | HTMLFormElement | FormData} args",
        "   * @param {Record<string, any>} [commandArgs]",
        "   * @returns {#{execution_type}}",
        "   */",
        "  #{method_name}(args, commandArgs = {}) {",
        *command_args_lines,
        "    return /** @type {#{execution_type}} */ (this._callMemberCommand(",
        "      {",
        "        args,",
        "        command: \"#{command_name}\",",
        "        primaryKey: this.primaryKey(),",
        "        collectionName: \"#{collection_name}\",",
        "        type: \"member\"",
        "      },",
        "      #{merged_command_args_expression}",
        "    ))",
        "  }"
      ]
    end
  end

  def command_args_lines(command_args)
    return [] if command_args.empty?

    [
      "    const defaultCommandArgs = #{JSON.pretty_generate(command_args)}",
      ""
    ]
  end

  def merged_command_args_expression(command_args)
    return "commandArgs" if command_args.empty?

    "{...defaultCommandArgs, ...commandArgs}"
  end

  def relationship_method_lines(relationships:, model_content:, model_class_name:)
    relationships.flat_map do |relationship_key_name, relationship|
      case relationship.fetch(:type).to_s
      when "belongs_to"
        belongs_to_relationship_method_lines(relationship:, relationship_key_name:, model_class_name:)
      when "has_many"
        build_has_many_relationship_method_lines(
          relationship:,
          model_content:,
          relationship_key_name:,
          model_class_name:
        )
      when "has_one"
        build_has_one_relationship_method_lines(
          relationship:,
          model_content:,
          relationship_key_name:,
          model_class_name:
        )
      else
        raise "Unknown relationship type: #{relationship.fetch(:type)}"
      end
    end
  end

  def belongs_to_relationship_method_lines(relationship:, relationship_key_name:, model_class_name:)
    relationship_name = relationship_key_name.to_s
    method_name = js_method_name(relationship_name)
    related_model_jsdoc_type = relationship_jsdoc_type(relationship)
    load_method_name = js_method_name("load_#{relationship_name}")
    ensure_method_name = js_method_name("ensure_#{relationship_name}_loaded")
    foreign_key_method_name = js_method_name(relationship.fetch(:foreign_key))
    options_primary_key = relationship.dig(:options, :primary_key)
    klass_primary_key = relationship.dig(:klass, :primary_key)
    ransack_key = "#{options_primary_key || klass_primary_key}_eq"
    related_model_class_reference = relationship_model_class_reference(relationship:, model_class_name:)

    [
      "",
      "  /** @returns {#{related_model_jsdoc_type} | null} */",
      "  #{method_name}() {",
      "    return this._readBelongsToReflection({modelClass: #{related_model_class_reference}, reflectionName: \"#{relationship_name}\"})",
      "  }",
      "",
      "  /** @returns {Promise<#{related_model_jsdoc_type} | null>} */",
      "  #{load_method_name}() {",
      "    if (!(\"#{foreign_key_method_name}\" in this) || typeof this.#{foreign_key_method_name} !== \"function\") {",
      "      throw new Error(\"Foreign key method wasn't defined: #{foreign_key_method_name}\")",
      "    }",
      "",
      "    const id = this.#{foreign_key_method_name}()",
      "    const ransack = {\"#{ransack_key}\": id}",
      "",
      "    return this._loadBelongsToReflection(",
      "      {",
      "        reflectionName: \"#{relationship_name}\",",
      "        model: this,",
      "        modelClass: #{related_model_class_reference}",
      "      },",
      "      {ransack}",
      "    )",
      "  }",
      "",
      "  /** @returns {Promise<#{related_model_jsdoc_type} | null>} */",
      *ensure_relationship_method_lines(ensure_method_name:, relationship_name:, method_name:, load_method_name:)
    ]
  end

  def build_has_many_relationship_method_lines(relationship:, model_content:, relationship_key_name:, model_class_name:) # rubocop:disable Metrics/MethodLength
    relationship_name = relationship_key_name.to_s
    method_name = js_method_name(relationship_name)
    load_method_name = js_method_name("load_#{relationship_name}")
    ensure_method_name = js_method_name("ensure_#{relationship_name}_loaded")
    related_model_jsdoc_type = relationship_jsdoc_type(relationship)
    active_record_name = relationship.dig(:active_record, :name)
    foreign_key = relationship.fetch(:foreign_key)
    options_as = relationship.dig(:options, :as)
    options_primary_key = relationship.dig(:options, :primary_key)
    options_through = relationship.dig(:options, :through)
    model_primary_key = model_content.dig(:model_class_data, :primaryKey)
    primary_key_method_name = js_method_name(options_primary_key || model_primary_key)
    related_model_class_reference = relationship_model_class_reference(relationship:, model_class_name:)

    lines = [
      "",
      "  /** @returns {import(\"@kaspernj/api-maker/build/collection.js\").default<typeof #{related_model_jsdoc_type}>} */",
      "  #{method_name}() {"
    ]

    if options_through
      lines.push(

        "    return new Collection(",
        "      {",
        "        reflectionName: \"#{relationship_key_name}\",",
        "        model: this,",
        "        modelClass: #{related_model_class_reference}",
        "      },",
        "      {",
        "        params: {",
        "          through: {",
        "            model: \"#{active_record_name}\",",
        "            id: this.primaryKey(),",
        "            reflection: \"#{relationship_name}\"",
        "          }",
        "        }",
        "      }",
        "    )"

      )
    else
      lines.push(

        "    if (!(\"#{primary_key_method_name}\" in this)) throw new Error(\"No such primary key method: #{primary_key_method_name}\")",
        "",
        *relationship_ransack_lines(foreign_key:, primary_key_method_name:, options_as:, active_record_name:)

      )
      lines.push(

        "",
        "    return new Collection(",
        "      {",
        "        reflectionName: \"#{relationship_key_name}\",",
        "        model: this,",
        "        modelClass: #{related_model_class_reference}",
        "      },",
        "      {ransack}",
        "    )"

      )
    end

    lines.push(

      "  }",
      "",
      "  /** @returns {Promise<Array<#{related_model_jsdoc_type}>>} */",
      "  #{load_method_name}() {"

    )

    if options_through
      lines.push(

        "    return this._loadHasManyReflection(",
        "      {",
        "        reflectionName: \"#{relationship_name}\",",
        "        model: this,",
        "        modelClass: #{related_model_class_reference}",
        "      },",
        "      {",
        "        params: {",
        "          through: {",
        "            model: \"#{model_content.dig(:model_class_data, :className)}\",",
        "            id: this.primaryKey(),",
        "            reflection: \"#{relationship_name}\"",
        "          }",
        "        }",
        "      }",
        "    )"

      )
    else
      lines.push(

        "    if (!(\"#{primary_key_method_name}\" in this)) throw new Error(\"No such primary key method: #{primary_key_method_name}\")",
        "",
        *relationship_ransack_lines(foreign_key:, primary_key_method_name:, options_as:, active_record_name:)
      )
      lines.push(

        "",
        "    return this._loadHasManyReflection(",
        "      {",
        "        reflectionName: \"#{relationship_name}\",",
        "        model: this,",
        "        modelClass: #{related_model_class_reference}",
        "      },",
        "      {ransack}",
        "    )"

      )
    end

    lines << "  }"
    lines.push(
      "",
      "  /** @returns {Promise<Array<#{related_model_jsdoc_type}>>} */",
      *ensure_relationship_method_lines(ensure_method_name:, relationship_name:, method_name:, load_method_name:, collection: true)
    )
    lines
  end

  def build_has_one_relationship_method_lines(relationship:, model_content:, relationship_key_name:, model_class_name:) # rubocop:disable Metrics/MethodLength
    relationship_name = relationship_key_name.to_s
    method_name = js_method_name(relationship_name)
    load_method_name = js_method_name("load_#{relationship_name}")
    ensure_method_name = js_method_name("ensure_#{relationship_name}_loaded")
    related_model_jsdoc_type = relationship_jsdoc_type(relationship)
    active_record_primary_key = relationship.dig(:active_record, :primary_key)
    foreign_key = relationship.fetch(:foreign_key)
    options_through = relationship.dig(:options, :through)
    primary_key_method_name = js_method_name(active_record_primary_key)
    related_model_class_reference = relationship_model_class_reference(relationship:, model_class_name:)

    lines = [
      "",
      "  /** @returns {#{related_model_jsdoc_type} | null} */",
      "  #{method_name}() {",
      "    return this._readHasOneReflection({modelClass: #{related_model_class_reference}, reflectionName: \"#{relationship_name}\"})",
      "  }",
      "",
      "  /** @returns {Promise<#{related_model_jsdoc_type} | null>} */",
      "  #{load_method_name}() {",
      "    if (!(\"#{primary_key_method_name}\" in this)) throw new Error(\"Primary key method wasn't defined: #{primary_key_method_name}\")",
      "",
      "    const id = this.#{primary_key_method_name}()"
    ]

    if options_through
      lines.push(

        "",
        "    return this._loadHasOneReflection(",
        "      {",
        "        reflectionName: \"#{relationship_name}\",",
        "        model: this,",
        "        modelClass: #{related_model_class_reference}",
        "      },",
        "      {",
        "        params: {",
        "          through: {",
        "            model: \"#{model_content.dig(:model_class_data, :className)}\",",
        "            id,",
        "            reflection: \"#{relationship_name}\"",
        "          }",
        "        }",
        "      }",
        "    )"

      )
    else
      lines.push(

        "    const ransack = {\"#{foreign_key}_eq\": id}",
        "",
        "    return this._loadHasOneReflection(",
        "      {",
        "        reflectionName: \"#{relationship_name}\",",
        "        model: this,",
        "        modelClass: #{related_model_class_reference}",
        "      },",
        "      {ransack}",
        "    )"

      )
    end

    lines.push(
      "  }",
      "",
      "  /** @returns {Promise<#{related_model_jsdoc_type} | null>} */",
      *ensure_relationship_method_lines(ensure_method_name:, relationship_name:, method_name:, load_method_name:)
    )
    lines
  end

  def relationship_ransack_lines(foreign_key:, primary_key_method_name:, options_as:, active_record_name:)
    filter = "\"#{foreign_key}_eq\": this.#{primary_key_method_name}()"
    return ["    const ransack = {#{filter}}"] unless options_as

    [
      "    const ransack = {",
      "      #{filter},",
      "      \"#{options_as}_type_eq\": \"#{active_record_name}\"",
      "    }"
    ]
  end

  def ensure_relationship_method_lines(ensure_method_name:, relationship_name:, method_name:, load_method_name:, collection: false)
    loaded_value = "this.#{method_name}()"
    loaded_value = "#{loaded_value}.loadedArray()" if collection

    [
      "  async #{ensure_method_name}() {",
      "    if (this.isAssociationLoadedUnderscore(\"#{relationship_name}\")) return #{loaded_value}",
      "",
      "    return this.#{load_method_name}()",
      "  }"
    ]
  end

  def relationship_jsdoc_type(relationship)
    relationship_resource_name = relationship.fetch(:resource_name)
    relationship_resource = resource_by_short_name.fetch(relationship_resource_name)
    relationship_file_name = relationship_resource.short_name.underscore.dasherize

    "import(\"./#{relationship_file_name}.js\").default"
  end

  def relationship_import_lines(relationships:, model_class_name:)
    import_lines = []

    relationship_import_models(relationships:, model_class_name:).each do |resource_name|
      relationship_resource = resource_by_short_name.fetch(resource_name)
      relationship_file_name = relationship_resource.short_name.underscore.dasherize

      import_lines << "import #{resource_name} from \"./#{relationship_file_name}.js\""
    end

    import_lines
  end

  # Command response types can reference model classes by name — commands whose succeed! values
  # can't be inferred from source declare their payload shape with RESPONSE_JSDOC_TYPE. The
  # generated model file has to import those classes so the JSDoc types resolve.
  def response_type_import_lines(model_content:, model_class_name:)
    collection_commands = model_content.fetch(:collection_commands)
    member_commands = model_content.fetch(:member_commands)
    relationships = model_content.fetch(:relationships)
    collection_name = model_content.dig(:model_class_data, :collectionName)

    response_types = (collection_commands.values + member_commands.values).filter_map do |command|
      ApiMaker::CommandResponseType.execute!(collection_name:, command_name: command.fetch(:name).to_s)
    end

    imported_model_names = relationship_import_models(relationships:, model_class_name:) + [model_class_name]

    response_types
      .flat_map { |response_type| response_type.scan(/[A-Z][A-Za-z0-9_]*/) }
      .uniq
      .select { |model_name| resource_by_short_name.key?(model_name) }
      .reject { |model_name| imported_model_names.include?(model_name) }
      .sort
      .map do |model_name|
        file_name = resource_by_short_name.fetch(model_name).short_name.underscore.dasherize

        "import #{model_name} from \"./#{file_name}.js\""
      end
  end

  def relationship_import_models(relationships:, model_class_name:)
    relationships.values
      .map { |relationship| relationship.fetch(:resource_name) }
      .uniq
      .reject { |resource_name| resource_name == model_class_name }
      .sort
  end

  def relationship_model_class_reference(relationship:, model_class_name:)
    relationship_resource_name = relationship.fetch(:resource_name)
    return model_class_name if relationship_resource_name == model_class_name

    relationship_resource_name
  end

  # An attribute that isn't a model column has nothing to derive a type from, so a resource can
  # declare the JavaScript type itself: attributes :seconds_left, jsdoc_type: "number | null".
  def attribute_jsdoc_type(attribute_data, resource:)
    declared_type = declared_jsdoc_type(attribute_data, resource)
    return declared_type if declared_type

    column_data = attribute_data[:column]
    return "string | null" if !column_data && attribute_data[:translated]
    return "any" unless column_data

    base_type = jsdoc_type_for_db_column(column_data.fetch(:type).to_s)
    return "#{base_type} | null" if column_data[:null]

    base_type
  end

  def declared_jsdoc_type(attribute_data, resource)
    resource._attributes.dig(attribute_data.fetch(:name), :args, :jsdoc_type)
  end

  def jsdoc_type_for_db_column(type)
    case type
    when "bigint", "decimal", "float", "integer"
      "number"
    when "boolean"
      "boolean"
    when "binary", "citext", "inet", "string", "text", "uuid"
      "string"
    when "date", "datetime", "time", "timestamp"
      "Date"
    when "json", "jsonb", "hstore"
      "Record<string, any> | Array<any>"
    else
      "any"
    end
  end

  def js_method_name(name)
    ApiMaker::JsMethodNamerService.execute!(name:)
  end
end
