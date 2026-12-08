class ApiMakerTable::ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true

  def self.ransackable_attributes(_auth_object = nil)
    @ransackable_attributes ||= (column_names + _ransackers.keys + _ransack_aliases.keys + attribute_aliases.keys).uniq
  end

  # Old version of method from Ransack 3
  def self.ransackable_associations(_auth_object = nil)
    @ransackable_associations ||= reflect_on_all_associations.map { |a| a.name.to_s }
  end
end
