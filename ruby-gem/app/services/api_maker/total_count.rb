class ApiMaker::TotalCount < ApiMaker::ApplicationService
  arguments :query

  def perform
    count = ApiMaker::PostgresJitControl.within_count(query) { query.except(:limit, :offset).size }
    count = count.size if count.respond_to?(:size) && !count.is_a?(Integer)

    succeed! count
  end
end
