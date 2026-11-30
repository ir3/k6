require "test_helper"
require "tmpdir"

# システム管理画面のバージョン情報（SystemInfo）のテスト
class SystemInfoTest < ActiveSupport::TestCase
  # 一時ディレクトリに .node-version と node_modules/<パッケージ>/package.json を作って渡す
  def with_fake_root(node_version: "99.9.9", packages: {})
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      File.write(root.join(".node-version"), "#{node_version}\n") if node_version
      packages.each do |name, content|
        FileUtils.mkdir_p(root.join("node_modules", name))
        File.write(root.join("node_modules", name, "package.json"), content)
      end
      yield root
    end
  end

  def version_of(items, name)
    items.find { |item| item.name == name }.version
  end

  test "items are in the order OS, Ruby, Rails, Node.js, Tailwind CSS, daisyUI, nginx" do
    assert_equal [ "OS", "Ruby", "Rails", "Node.js", "Tailwind CSS", "daisyUI", "nginx" ], SystemInfo.items.map(&:name)
  end

  # OS の版のファイル（本物と同じ形）を一時ディレクトリに作る。nil のファイルは作らない
  UBUNTU_OS_RELEASE = <<~TEXT
    PRETTY_NAME="Ubuntu 24.04.3 LTS"
    NAME="Ubuntu"
    VERSION_ID="24.04"
    VERSION="24.04.3 LTS (Noble Numbat)"
    ID=ubuntu
  TEXT
  MAC_PLIST = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <plist version="1.0">
    <dict>
    \t<key>ProductBuildVersion</key>
    \t<string>25G83</string>
    \t<key>ProductName</key>
    \t<string>macOS</string>
    \t<key>ProductUserVisibleVersion</key>
    \t<string>26.6.2</string>
    \t<key>ProductVersion</key>
    \t<string>26.6.2</string>
    </dict>
    </plist>
  XML

  def os_item_with(os_release: nil, mac_plist: nil)
    Dir.mktmpdir do |dir|
      linux = File.join(dir, "os-release")
      mac = File.join(dir, "SystemVersion.plist")
      File.write(linux, os_release) if os_release
      File.write(mac, mac_plist) if mac_plist
      SystemInfo.items(os_release: linux, mac_system_version: mac).find { |item| item.name == "OS" }
    end
  end

  test "the OS on Ubuntu is the PRETTY_NAME of /etc/os-release" do
    item = os_item_with(os_release: UBUNTU_OS_RELEASE)
    assert_equal "Ubuntu 24.04.3 LTS", item.version
    assert item.source.end_with?("os-release")
  end

  test "the OS on Linux without PRETTY_NAME is NAME and VERSION_ID" do
    assert_equal "Ubuntu 24.04", os_item_with(os_release: "NAME=\"Ubuntu\"\nVERSION_ID=\"24.04\"\n").version
  end

  test "the OS on a Mac is the product name and version of SystemVersion.plist" do
    item = os_item_with(mac_plist: MAC_PLIST)
    assert_equal "macOS 26.6.2", item.version
    assert_equal "SystemVersion.plist", item.source
  end

  test "the OS is nil when neither file can be read" do
    item = os_item_with
    assert_nil item.version
    assert_includes item.source, "/etc/os-release"
    assert_nil os_item_with(mac_plist: "<plist><dict></dict></plist>").version
  end

  test "the OS of this machine is read" do
    item = SystemInfo.items.find { |i| i.name == "OS" }
    if File.exist?(SystemInfo::OS_RELEASE) || File.exist?(SystemInfo::MAC_SYSTEM_VERSION)
      assert item.version.present?, "この機械の OS の版が読めない"
    end
  end

  # nginx の代わりに、`-v` で本物と同じ形の1行を標準エラーに出す実行ファイルを作る
  def with_fake_nginx(output, executable: true)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "nginx")
      File.write(path, "#!/bin/sh\necho '#{output}' >&2\n")
      File.chmod(executable ? 0o755 : 0o644, path)
      yield path
    end
  end

  def nginx_version_with(paths)
    version_of(SystemInfo.items(nginx_paths: paths), "nginx")
  end

  test "nginx comes from the output of nginx -v" do
    with_fake_nginx("nginx version: nginx/1.24.0 (Ubuntu)") do |path|
      assert_equal "1.24.0", nginx_version_with([ path ])
    end
  end

  test "the first nginx that exists is used" do
    with_fake_nginx("nginx version: nginx/1.26.3") do |path|
      assert_equal "1.26.3", nginx_version_with([ "/no/such/nginx", path ])
    end
  end

  test "nginx is nil when it is not installed, not executable or the output is unexpected" do
    assert_nil nginx_version_with([ "/no/such/nginx" ])
    with_fake_nginx("nginx version: nginx/1.24.0", executable: false) do |path|
      assert_nil nginx_version_with([ path ])
    end
    with_fake_nginx("something else") do |path|
      assert_nil nginx_version_with([ path ])
    end
  end

  test "Ruby and Rails come from the running process" do
    items = SystemInfo.items
    assert_equal RUBY_VERSION, version_of(items, "Ruby")
    assert_equal Rails.version, version_of(items, "Rails")
  end

  test "Node.js comes from .node-version of the repository" do
    expected = File.read(Rails.root.join(".node-version")).strip
    assert_equal expected, version_of(SystemInfo.items, "Node.js")
  end

  test "Node.js, Tailwind CSS and daisyUI are read from the given root" do
    packages = {
      "tailwindcss" => '{"name":"tailwindcss","version":"4.3.5"}',
      "daisyui" => '{"name":"daisyui","version":"5.7.50"}'
    }
    with_fake_root(node_version: "26.13.0", packages: packages) do |root|
      items = SystemInfo.items(root: root)
      assert_equal "26.13.0", version_of(items, "Node.js")
      assert_equal "4.3.5", version_of(items, "Tailwind CSS")
      assert_equal "5.7.50", version_of(items, "daisyUI")
    end
  end

  test "a root given as a String works too" do
    with_fake_root(node_version: "26.13.0") do |root|
      assert_equal "26.13.0", version_of(SystemInfo.items(root: root.to_s), "Node.js")
    end
  end

  test "versions that cannot be read are nil, not an error" do
    with_fake_root(node_version: nil) do |root|
      items = SystemInfo.items(root: root)
      assert_nil version_of(items, "Node.js")
      assert_nil version_of(items, "Tailwind CSS")
      assert_nil version_of(items, "daisyUI")
      # Ruby と Rails は影響を受けない
      assert_equal RUBY_VERSION, version_of(items, "Ruby")
    end
  end

  test "a blank .node-version is nil" do
    with_fake_root(node_version: "  ") do |root|
      assert_nil version_of(SystemInfo.items(root: root), "Node.js")
    end
  end

  test "a broken or versionless package.json is nil" do
    packages = {
      "tailwindcss" => "{ this is not json",
      "daisyui" => '{"name":"daisyui"}'
    }
    with_fake_root(packages: packages) do |root|
      items = SystemInfo.items(root: root)
      assert_nil version_of(items, "Tailwind CSS")
      assert_nil version_of(items, "daisyUI")
    end
  end

  test "a package.json that is not a JSON object is nil" do
    with_fake_root(packages: { "tailwindcss" => '["4.3.5"]', "daisyui" => '{"version":5}' }) do |root|
      items = SystemInfo.items(root: root)
      assert_nil version_of(items, "Tailwind CSS")
      assert_nil version_of(items, "daisyUI")
    end
  end
end
