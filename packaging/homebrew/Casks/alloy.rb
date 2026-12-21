# Homebrew cask for Alloy (GitHub issue 2). It goes in a tap of Alloy's own: a public repository named
# homebrew-alloy, with this file at Casks/alloy.rb. People then install with
#   brew tap flakeidea/alloy && brew trust flakeidea/alloy && brew install --cask alloy
# (Homebrew asks people to trust a tap that isn't its own before it installs from it.)
# Each release: set version and sha256 from https://flake.co.in/alloy/latest.json. Alloy updates itself, so
# `auto_updates true` leaves updates to the app (brew upgrade --greedy still can).
cask "alloy" do
  version "3.0.2"
  sha256 "3cf33cc39b996a9cbddbd72a34bf9604c7d9d6e66ed1f4b029079603f5dafe05"

  url "https://flake.co.in/downloads/Alloy-#{version}.zip"
  name "Alloy"
  desc "Runs Windows games"
  homepage "https://flake.co.in/"

  livecheck do
    url "https://flake.co.in/alloy/latest.json"
    strategy :json do |json|
      json["version"]
    end
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Alloy.app"

  # No zap stanza: Alloy's folder holds people's Windows environments and the games installed in them.
end
