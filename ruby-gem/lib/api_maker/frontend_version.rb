require "digest"

# Identifies the deployed frontend build so already-loaded clients can detect
# that a newer release landed under their page and prompt for a reload.
module ApiMaker::FrontendVersion
  MANIFEST_PATH = "public/packs/manifest.json".freeze

  def self.current
    @current ||= compute
  end

  def self.compute
    manifest_path = Rails.root.join(MANIFEST_PATH)
    return nil unless File.file?(manifest_path)

    Digest::SHA256.hexdigest(File.read(manifest_path))[0, 12]
  end
end
