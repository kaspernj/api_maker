require "rails_helper"

describe "bootstrap - live table - per page" do
  let(:user_admin) { create :user, admin: true }

  def task_row_count
    page.evaluate_script("document.querySelectorAll(\"[data-class='task-row']\").length")
  end

  it "changes the amount of records shown per page" do
    tasks = []
    characters = %w[0 1 2 3 4 5 6 7 8 9]

    9.downto(0) do |number1|
      9.downto(0) do |number2|
        tasks << create(:task, name: "#{characters[number1]}#{characters[number2]}-task")
      end
    end

    login_as user_admin
    visit bootstrap_live_table_path
    wait_for_expect { expect(all("[data-class='task-row']").length).to eq 30 }
    wait_for_and_find(".per-page-select").select(60)
    wait_for_expect { expect(all("[data-class='task-row']").length).to eq 60 }
    wait_for_and_find(".per-page-select").select("All")
    wait_for_expect { expect(all("[data-class='task-row']").length).to eq 100 }
  end

  it "warns before loading a dangerous number of rows and lets the user proceed or cancel" do
    project = create(:project)
    threshold = 40
    row_count = threshold + 1
    create_list(:task, row_count, project:)

    login_as user_admin
    visit bootstrap_live_table_path(dangerous_row_count_threshold: threshold)
    wait_for_selector :xpath, "(//*[@data-class='task-row'])[30]"
    expect(task_row_count).to eq 30

    # Selecting "All" above the configured threshold warns without loading everything.
    wait_for_and_find(".per-page-select").select("All")
    wait_for_selector "[data-testid='large-per-page-warning-modal']"
    expect(task_row_count).to eq 30

    # Cancelling keeps the current per-page.
    wait_for_and_find("[data-testid='large-per-page-cancel-button']").click
    wait_for_no_selector "[data-testid='large-per-page-warning-modal']"
    expect(task_row_count).to eq 30

    # Proceeding loads all the rows.
    wait_for_and_find(".per-page-select").select("All")
    wait_for_selector "[data-testid='large-per-page-warning-modal']"
    wait_for_and_find("[data-testid='large-per-page-proceed-button']").click
    wait_for_no_selector "[data-testid='large-per-page-warning-modal']"
    wait_for_selector :xpath, "(//*[@data-class='task-row'])[#{row_count}]"
    expect(task_row_count).to eq row_count
  end
end
