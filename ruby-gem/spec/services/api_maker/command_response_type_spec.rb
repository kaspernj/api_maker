require "rails_helper"
require "tmpdir"

describe ApiMaker::CommandResponseType do
  it "infers literal succeed! payload types" do
    define_fixture_command(namespace: "response_types_literals", command_name: "LiteralsCommand", body: <<~RUBY)
      def execute!
        succeed!(token: "abc", count: 3, ratio: 1.5, flag: true, missing: nil, computed: build_token, local: payload)
      end
    RUBY

    expect(described_class.execute!(collection_name: "response_types_literals", command_name: "literals_command"))
      .to eq("{token: string, count: number, ratio: number, flag: boolean, missing: null, computed: unknown, local: unknown}")
  end

  it "infers nested hash payload types" do
    define_fixture_command(namespace: "response_types_nested", command_name: "NestedCommand", body: <<~RUBY)
      def execute!
        succeed!(test: {task: Task.find(1)})
      end
    RUBY

    expect(described_class.execute!(collection_name: "response_types_nested", command_name: "nested_command"))
      .to eq("{test: {task: unknown}}")
  end

  it "unions the shapes of multiple succeed! calls" do
    define_fixture_command(namespace: "response_types_branches", command_name: "BranchesCommand", body: <<~RUBY)
      def execute!
        if admin?
          succeed!(token: "abc", role: "admin")
        else
          succeed!(token: "abc")
        end
      end
    RUBY

    expect(described_class.execute!(collection_name: "response_types_branches", command_name: "branches_command"))
      .to eq("{token: string, role: string} | {token: string}")
  end

  it "excludes framework plumbing keys" do
    define_fixture_command(namespace: "response_types_plumbing", command_name: "PlumbingCommand", body: <<~RUBY)
      def execute!
        succeed!(api_maker_args:, visible: true)
      end
    RUBY

    expect(described_class.execute!(collection_name: "response_types_plumbing", command_name: "plumbing_command"))
      .to eq("{visible: boolean}")
  end

  it "returns nil for a non-literal succeed! payload" do
    define_fixture_command(namespace: "response_types_variable", command_name: "VariableCommand", body: <<~RUBY)
      def execute!
        succeed!(payload)
      end
    RUBY

    expect(described_class.execute!(collection_name: "response_types_variable", command_name: "variable_command")).to be_nil
  end

  it "returns nil for a bare succeed!" do
    define_fixture_command(namespace: "response_types_bare", command_name: "BareCommand", body: <<~RUBY)
      def execute!
        succeed!
      end
    RUBY

    expect(described_class.execute!(collection_name: "response_types_bare", command_name: "bare_command")).to be_nil
  end

  it "returns nil for an unknown command class" do
    expect(described_class.execute!(collection_name: "response_types_missing", command_name: "missing_command")).to be_nil
  end

  it "returns nil when a succeed! call has a non-symbol key" do
    define_fixture_command(namespace: "response_types_string_key", command_name: "StringKeyCommand", body: <<~RUBY)
      def execute!
        succeed!("string-key" => true)
      end
    RUBY

    expect(described_class.execute!(collection_name: "response_types_string_key", command_name: "string_key_command")).to be_nil
  end

  it "uses the declared RESPONSE_JSDOC_TYPE over source inference" do
    define_fixture_command(namespace: "response_types_declared", command_name: "DeclaredCommand", body: <<~RUBY)
      RESPONSE_JSDOC_TYPE = "{token: Token}"

      def execute!
        succeed!(token: build_token, literal: "abc")
      end
    RUBY

    expect(described_class.execute!(collection_name: "response_types_declared", command_name: "declared_command"))
      .to eq("{token: Token}")
  end

  it "raises for a blank RESPONSE_JSDOC_TYPE" do
    define_fixture_command(namespace: "response_types_blank_declaration", command_name: "BlankDeclarationCommand", body: <<~RUBY)
      RESPONSE_JSDOC_TYPE = ""

      def execute!
        succeed!(token: "abc")
      end
    RUBY

    expect { described_class.execute!(collection_name: "response_types_blank_declaration", command_name: "blank_declaration_command") }
      .to raise_error(ArgumentError, /must be a non-blank String/)
  end

private

  # The fixture files must outlive their definition — the extractor reads the
  # command source from its original location.
  def define_fixture_command(namespace:, command_name:, body:)
    fixture_dir = File.join(Dir.tmpdir, "api_maker_command_response_type_fixtures")
    FileUtils.mkdir_p(fixture_dir)
    file_path = File.join(fixture_dir, "#{namespace}_#{command_name.underscore}.rb")

    File.write(file_path, <<~RUBY)
      module Commands
        module #{namespace.camelize}
          class #{command_name} < Commands::ApplicationCommand
      #{body}
          end
        end
      end
    RUBY

    require file_path
  end
end
