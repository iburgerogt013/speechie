cask "speechie" do
  version "1.0.0"
  # Replace :no_check with the SHA-256 of speechie-macos-universal.dmg from SHA256SUMS.txt on release.
  sha256 :no_check

  url "https://github.com/iburgerogt013/speechie/releases/download/v#{version}/speechie-macos-universal.dmg"
  name "Speechie"
  desc "Local-first, privacy-focused speech-to-text, speaker diarization, and AI summarizer"
  homepage "https://github.com/iburgerogt013/speechie"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :monterey"

  app "Speechie.app"

  zap trash: [
    "~/Library/Application Support/org.speechie.speechie",
    "~/Library/Caches/org.speechie.speechie",
    "~/Library/Preferences/org.speechie.speechie.plist",
    "~/Library/Saved Application State/org.speechie.speechie.savedState",
  ]
end
