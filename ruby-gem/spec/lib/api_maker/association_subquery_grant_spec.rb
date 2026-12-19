require "rails_helper"

describe ApiMaker::AssociationSubqueryGrant do
  let(:ability) { ApiMaker::Ability.new }
  let(:resource) { Resources::CustomerResource.new(ability:, locals: {}, model: nil) }

  it "composes with other grants and denials and matches the instance checks" do
    permitted_customer = create(:customer, name: "Allowed")
    denied_customer = create(:customer, name: "Allowed")
    outside_scope = create(:customer)
    no_matching_account = create(:customer, name: "Allowed")
    independently_permitted = create(:customer)
    account_names = ["Shared account", "O'Brien"]

    account_names.each { |name| create(:account, customer: permitted_customer, name:) }
    create(:account, customer: denied_customer, name: account_names.first)
    create(:account, customer: outside_scope, name: account_names.first)
    create(:account, customer: no_matching_account)
    create(:account, customer: independently_permitted, name: "Independent grant")

    expect(ability.loader).to receive(:load_model_class).with(Customer).at_least(:once)
    resource.can_with_association_subquery(:read, Customer, :accounts, matching: {name: account_names}, conditions: {name: "Allowed"})
    ability.can(:read, Customer, accounts: {name: "Independent grant"})
    ability.cannot(:read, Customer, id: denied_customer.id)

    customers = [permitted_customer, denied_customer, outside_scope, no_matching_account, independently_permitted]
    [:subquery, :joined_alias_exists_subquery].each do |strategy|
      query = Customer.accessible_by(ability, :read, strategy:)

      expect(query.to_sql).to include('IN (SELECT "accounts"."customer_id"')
      expect(query.ids).to contain_exactly(permitted_customer.id, independently_permitted.id)
    end
    expect(customers.select { |customer| ability.can?(:read, customer) }).to eq([permitted_customer, independently_permitted])
  end

  it "grants no records when the match list is empty" do
    customer = create(:customer)
    create(:account, customer:)

    expect(ability.loader).to receive(:load_model_class).with(Customer).at_least(:once)
    resource.can_with_association_subquery(:read, Customer, :accounts, matching: {name: []})

    expect(Customer.accessible_by(ability, :read)).to be_empty
    expect(ability.can?(:read, customer)).to be(false)
  end

  it "rejects a through association" do
    expect do
      resource.can_with_association_subquery(:read, Customer, :projects, matching: {name: "Project"})
    end.to raise_error(ArgumentError, /direct has_many/)
  end

  it "rejects association conditions that could match missing children" do
    expect do
      resource.can_with_association_subquery(:read, Customer, :accounts, matching: {name: nil})
    end.to raise_error(ArgumentError, /column conditions/)
  end
end
