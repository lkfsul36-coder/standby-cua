# DRAFT Homebrew formula - no tap published yet. Do not claim `brew install` works yet.
# To publish: create lkfsul36-coder/homebrew-tap, copy this to Formula/standby-cua.rb,
# set url/sha256 to a tagged release tarball, test with `brew install --build-from-source`.
class StandbyCua < Formula
  desc "Approval-gated standby computer-use MCP (Guide/Control)"
  homepage "https://github.com/lkfsul36-coder/standby-cua"
  url "https://github.com/lkfsul36-coder/standby-cua/archive/refs/tags/v0.2.5.tar.gz"
  sha256 "REPLACE_WITH_TARBALL_SHA256"
  license "MIT"
  depends_on "python@3.12"
  def install
    libexec.install "cua-server.py", "bridge.py"
    (bin/"standby-cua").write <<~EOS
      #!/bin/sh
      exec python3 "#{libexec}/cua-server.py" "$@"
    EOS
  end
  test do
    assert_match "standby", shell_output("#{bin}/standby-cua --help 2>&1", 0)
  end
end
