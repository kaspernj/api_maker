require "rails_helper"
require "fileutils"
require "tmpdir"

describe ApiMaker::FrontendVersion do
  it "returns nil when the packs manifest is missing" do
    allow(Rails).to receive(:root).and_return(Pathname.new("/nonexistent"))

    expect(described_class.compute).to be_nil
  end

  it "returns a short hash of the manifest contents" do
    Dir.mktmpdir do |tmp_dir|
      root = Pathname.new(tmp_dir)
      manifest = "{\"entry\":\"/packs/js/entry.js\"}"
      FileUtils.mkdir_p(root.join("public/packs"))
      File.write(root.join("public/packs/manifest.json"), manifest)
      allow(Rails).to receive(:root).and_return(root)

      expect(described_class.compute).to eq(Digest::SHA256.hexdigest(manifest)[0, 12])
    end
  end
end
