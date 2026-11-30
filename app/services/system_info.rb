# frozen_string_literal: true

require "json"
require "open3"

# システム管理画面に出す、ソフトウェアのバージョン情報を集める。
#
# 取得元は項目ごとに違う。本番ではNodeはビルド（yarn install / assets:precompile）専用で、
# Pumaを動かすsystemdのPATHにnodenvが入っていないため、動いているプロセスから `node -v` は呼べない
# （DEPLOY.md 参照）。そこで次のように、どの環境でも同じ方法で読めるものから取る。
#
#   Ruby / Rails ........... 動いているプロセス自身の値（RUBY_VERSION / Rails.version）
#   Node.js ................ .node-version（デプロイで入れるバージョンの正。DEPLOY.md 参照）
#   Tailwind CSS / daisyUI . node_modules に入っているパッケージの package.json（yarn install 済みの版）
#   nginx .................. `nginx -v` の出力。nginx は ConoHa 本番サーバにだけある（開発の Mac には無いので「不明」）。
#                            systemd の PATH に頼らないように、置き場所（NGINX_PATHS）を直接見る
#
# 読めなかった項目は version を nil にして返す（画面側で「不明」と出す）。
# 状態を見るだけの画面なので、ファイルが無い・壊れているくらいで画面ごと落とさない。
module SystemInfo
  Item = Data.define(:name, :version, :source)

  # nginx の置き場所の候補（Ubuntu の apt で入れると /usr/sbin/nginx）
  NGINX_PATHS = %w[/usr/sbin/nginx /usr/local/sbin/nginx].freeze

  module_function

  def items(root: Rails.root, nginx_paths: NGINX_PATHS)
    root = Pathname(root)
    [
      Item.new("Ruby", RUBY_VERSION, "実行中のプロセス"),
      Item.new("Rails", Rails.version, "実行中のプロセス"),
      Item.new("Node.js", read_text(root.join(".node-version")), ".node-version"),
      Item.new("Tailwind CSS", npm_package_version(root, "tailwindcss"), "node_modules"),
      Item.new("daisyUI", npm_package_version(root, "daisyui"), "node_modules"),
      Item.new("nginx", nginx_version(nginx_paths), "nginx -v（本番サーバのみ）")
    ]
  end

  # テキストファイルの中身（前後の空白を除く）。無い・空なら nil
  def read_text(path)
    text = File.read(path).strip
    text.empty? ? nil : text
  rescue SystemCallError
    nil
  end

  # node_modules/<パッケージ名>/package.json の "version"。読めなければ nil
  def npm_package_version(root, package_name)
    json = JSON.parse(File.read(root.join("node_modules", package_name, "package.json")))
    version = json["version"] if json.is_a?(Hash)
    version.is_a?(String) && !version.empty? ? version : nil
  rescue SystemCallError, JSON::ParserError
    nil
  end

  # `nginx -v` の版（「nginx version: nginx/1.24.0 (Ubuntu)」の 1.24.0）。nginx が無い・読めなければ nil。
  # nginx -v は設定ファイルを読まないので、root でなくても動く。出力は標準エラーに出る
  def nginx_version(paths)
    path = paths.find { |candidate| File.file?(candidate) && File.executable?(candidate) }
    return nil unless path

    output, _status = Open3.capture2e(path, "-v")
    output[%r{nginx/(\d+(?:\.\d+)+)}, 1]
  rescue SystemCallError
    nil
  end
end
