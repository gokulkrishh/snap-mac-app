cask "snap" do
  version "1.0.3"
  sha256 "PLACEHOLDER_UPDATED_BY_CI_ON_RELEASE"

  url "https://github.com/gokulkrishh/snap-mac-app/releases/download/v#{version}/Snap.zip"
  name "Snap"
  desc "Window manager for macOS"
  homepage "https://github.com/gokulkrishh/snap-mac-app"

  auto_updates true

  app "Snap.app"

  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-cr", "#{appdir}/Snap.app"],
                   sudo: false
  end

  uninstall quit: "gokulkrishh.snap"

  zap trash: [
    "~/Library/Preferences/gokulkrishh.snap.plist",
    "~/Library/Application Support/Snap",
  ]
end
