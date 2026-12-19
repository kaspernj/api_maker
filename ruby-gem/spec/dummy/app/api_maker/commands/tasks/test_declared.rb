class Commands::Tasks::TestDeclared < Commands::ApplicationCommand
  RESPONSE_JSDOC_TYPE = "{task_detail: TaskDetail}".freeze

  def execute!
    succeed!(task_detail: TaskDetail.first)
  end
end
