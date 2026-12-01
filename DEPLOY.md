# デプロイ手順（ConoHa本番）

Docker・Kamalは使わず、systemd + nginx の直接実行。

## 前提

- サーバー: ConoHa、作業ディレクトリ `/var/www/k6`
- Rails Puma は systemd ユニット `k6.service` で常駐
- Ruby/Node は anyenv 配下の rbenv/nodenv で管理（`/opt/anyenv/`）

## 通常のデプロイ手順

```bash
cd /var/www/k6
git pull

# 入れるバージョンは `git pull` で更新された .ruby-version / .node-version の中身（cat で確認）。
# サーバー上でこの2ファイルを手で書き換えない（`rbenv local` / `nodenv local` も同じく書き換える）。
# 先に書き換えると、次の `git pull` が「local changes would be overwritten」で止まる
# （下の「`git pull` が `.node-version` のローカル変更で止まったとき」参照）。

# .ruby-versionが変わっていたら、rbenvで新バージョンを入れる
RBENV_ROOT=/opt/anyenv/envs/rbenv /opt/anyenv/envs/rbenv/bin/rbenv install <新バージョン>

# .node-versionが変わっていたら、nodenvで新バージョンを入れる
NODENV_ROOT=/opt/anyenv/envs/nodenv /opt/anyenv/envs/nodenv/bin/nodenv install <新バージョン>
NODENV_ROOT=/opt/anyenv/envs/nodenv /opt/anyenv/envs/nodenv/versions/<新バージョン>/bin/npm install -g yarn
NODENV_ROOT=/opt/anyenv/envs/nodenv /opt/anyenv/envs/nodenv/bin/nodenv rehash

bundle install

# Rails本番環境変数をこのシェルにも読み込む（systemdのk6.serviceと同じ値）
for kv in $(sudo systemctl show k6 --property=Environment | sed 's/^Environment=//'); do export "$kv"; done

# node/yarnをPATHに通す（↑でsystemd側のPATH（nodenv抜き）に上書きされるため、必ず"後"に実行）
export PATH="/opt/anyenv/envs/nodenv/shims:/opt/anyenv/envs/nodenv/bin:$PATH"
yarn -v   # 1.22.x系（nodenv shims）が出ることを確認。出なければ上のPATH設定を忘れている

# アセットビルド + フィンガープリント生成（cssやjsを変更した場合は必須）
# ↑の`for kv in ...`（SECRET_KEY_BASE等の読み込み）を済ませたシェルで実行すること。
# これを飛ばして`yarn install`から単独で実行すると、`assets:precompile`が
# `ArgumentError: Missing secret_key_base for 'production' environment`で落ちる
# （本番はmaster.keyを置かず、SECRET_KEY_BASEをk6.serviceの環境変数としてのみ
# 持っているため。2026-09-11に実際発生）。
yarn install
# k.cssを変更した場合は、この cp が必須（省くと、builds 側の古い k.css が配られる。理由は下の「k.css は cp が必須」参照）
cp app/assets/stylesheets/k.css app/assets/builds/k.css
RAILS_ENV=production bin/rails assets:precompile

# マイグレーションがあれば
RAILS_ENV=production bin/rails db:migrate

# Pumaへ反映
sudo systemctl restart k6
```

- `yarn install` … package.json の依存関係をインストール（package.json 変更時のみ必要、毎回実行しても無害）
- `bin/rails assets:precompile` … 内部で `yarn build`（esbuild）・`yarn build:css`（Tailwind）を実行した後、**ダイジェスト（フィンガープリント）付きファイル名を生成して `public/assets` に配置する**（Propshaft本体の仕事）

**`yarn build && yarn build:css` だけでは不十分。** nginx の設定（[config/nginx/k6.conf](config/nginx/k6.conf)）は `/assets/` 配下をPumaを経由せず直接静的ファイルとして配信するため、Railsのビューヘルパーが参照するダイジェスト付きファイル名と実ファイルが一致している必要がある。`assets:precompile` を省略すると、古いダイジェストファイル・古いmanifestが残ったままになり、**コードは更新されても画面は旧レイアウトのまま**になる（2026-07-08に実際発生）。

**`k.css` は `cp app/assets/stylesheets/k.css app/assets/builds/k.css` が必須（`k.css` を変更したデプロイでは、省けない）。** 理由は3つ。

- `k.css` は Tailwind の出力ではなく、`app/assets/stylesheets/` に直接書いた CSS で、`yarn build:css` は `app/assets/builds/` に `application.css` しか作らない。つまり `k.css` を `builds/` に置く処理は、この `cp` しか無い
- Propshaft は `config.assets.paths` の順に探す。本番では `app/assets/builds` が `app/assets/stylesheets` より**先**なので、`builds/k.css` があると、そちらが配られる（`bin/rails runner` で `Rails.application.config.assets.paths` を表示して確認した。2026-11-12）
- `app/assets/builds/*` は `.gitignore` の対象で、`git pull` では更新されない。前回のデプロイでコピーした古い `k.css` が、サーバー上に残り続ける

したがって、`cp` を省くと、`git pull` で `app/assets/stylesheets/k.css` が新しくなっても、`assets:precompile` は **`builds/` の古い `k.css`** にダイジェストを付けて配る。コードは新しいのに、`k.css` の変更（色・余白・固定見出しの位置など）だけが画面に出ない。2026-11-12 に、出力日の項目名の色を `k.css` で変更したデプロイで、色が本番の画面に変わらなかった（`cp` と `assets:precompile` をやり直して再起動したら、変わった。開発環境では、Propshaft が `stylesheets/` を直接配るので、変わって見える。開発で確認できても、本番に出ているとは限らない）。

サーバーで、どこまで新しいかを確かめるには、変更したクラス名などを `grep` する（出力が 1 以上なら新しい。0 なら、その場所が古い）。

```bash
grep -c "変更したクラス名" app/assets/stylesheets/k.css app/assets/builds/k.css public/assets/k-*.css
```

`public/assets/k-*.css` は、ダイジェストが違うファイルが複数あるので、一番新しいものが 1 以上かを見る。直すには、`cp` → `assets:precompile` → `sudo systemctl restart k6` をやり直し、ブラウザで再読み込みする（古い HTML が古い CSS の名前を覚えていることがある）。

`sudo systemctl restart k6` は毎回必須（本番は `config.cache_classes = true` でコード変更を自動リロードしないため、`git pull` だけでは反映されない）。

### データは Mac で作った DB を丸ごとコピーする（個別の取り込みは ConoHa ではしない）

Access のデータは **Mac で SQLite3 に変換（`db/import/` のスクリプト）し、その DB を ConoHa へ丸ごとコピー**する。
ConoHa で `db/import/*.rb` を個別に流したり、テーブルだけ流し込んだりはしない。
在庫メンテナンスの `stock_settings`（標準在庫数・予測量・旧部品コード・補足情報・非表示）も、Mac で
`bin/rails runner db/import/import_stock_settings.rb` を実行して取り込み、コピーに含める。
コピーする DB はマイグレーション済み（`schema_migrations` が最新）なので、コピー後に ConoHa で `db:migrate` は要らない。

コピーはいつもの `scp` 1本。ただし **送る直前に、本番のアカウントを取り込み（`bin/pull_accounts`）、WAL を本体に書き戻す**（`wal_checkpoint`）。

```bash
# Mac 側
cd ~/k6
bin/pull_accounts --dry-run   # 初回や不安なときは先にこれで、何が変わるか見る
bin/pull_accounts             # ConoHa で変わったパスワード・権限・新規登録を、Mac の DB に取り込む
sqlite3 storage/development.sqlite3 "DELETE FROM sessions;"   # Mac のログイン履歴を本番へ持ち込まない（Mac では再ログインになる）
sqlite3 storage/development.sqlite3 "PRAGMA wal_checkpoint(TRUNCATE);"
scp storage/development.sqlite3 kobeengine@kobeengine.com:/var/www/k6/storage/production.sqlite3
```

`bin/pull_accounts` は、ConoHa 側で次を **`ssh` 1回で自動実行する**。必要なのは `users` と `user_profiles` だけなので、DB 全体（90MB 近く）は送らず、
この 2 テーブルを SQL に書き出して（数十 KB）Mac へ流し、Mac で組み立て直す。本番の DB は読むだけで、止めない（WAL なので書き込みとぶつからない）。
`kobeengine` ユーザーは公開鍵ではなくパスワード認証なので、聞かれるパスワードは1回（`ssh` を1本にしているのはそのため）。

```bash
# ConoHa 側（bin/pull_accounts が自動で実行する。手で実行する必要はない）
sqlite3 -cmd ".timeout 5000" /var/www/k6/storage/production.sqlite3 ".dump users user_profiles"
```

自動の `ssh` が通らないときは、ConoHa で次を手で実行し、Mac で取り込む（取り込みの結果は同じ）。

```bash
# ConoHa 側
sqlite3 /var/www/k6/storage/production.sqlite3 ".dump users user_profiles" > /tmp/k6_prod_accounts.sql

# Mac 側: 取ってきて、DB に組み立てて、取り込む
scp kobeengine@kobeengine.com:/tmp/k6_prod_accounts.sql /tmp/
sqlite3 /tmp/k6_prod_accounts.sqlite3 < /tmp/k6_prod_accounts.sql
bin/pull_accounts --snapshot /tmp/k6_prod_accounts.sqlite3
rm -f /tmp/k6_prod_accounts.sql /tmp/k6_prod_accounts.sqlite3   # パスワードのハッシュが入っているので、使い終わったら消す
ssh kobeengine@kobeengine.com "rm -f /tmp/k6_prod_accounts.sql"   # ConoHa 側も消す
```

```bash
# ConoHa 側: コピー後に反映する（「通常のデプロイ手順」と同じ）
sudo systemctl restart k6
```

- **`wal_checkpoint` を忘れない。** Mac の開発 DB は WAL モードで、直近の変更は `development.sqlite3-wal` に入っている。
  `scp` は本体ファイルだけを送るので、WAL に残った変更は ConoHa に行かない（開発サーバーを止めると本体に書き戻される）。
  `wal_checkpoint` の結果の先頭が `0` なら書き戻し完了。`1` なら開発サーバーが使用中なので、止めてからやり直す。
- 念のため: ConoHa の `storage/` に `production.sqlite3-wal` / `production.sqlite3-shm` が残っていると、古い WAL が
  新しい DB に適用されて壊れる恐れがある。コピーの前後で `k6` を止められるなら、止めてから WAL/SHM を消して差し替えると確実。
- **開発 DB の中身がそのまま本番に入る。** そのため、動作確認用のアカウント（`preview-check@kobeengine.com`）は開発 DB に入れない。
  ブラウザでの動作確認は、開発 DB のコピー `storage/preview.sqlite3` を使う（`bin/prepare_preview`。`.claude/launch.json` の `rails-preview` が `K6_DB=storage/preview.sqlite3` で起動）。
  送る前に `sqlite3 storage/development.sqlite3 "select email_address from users"` で、見覚えのないアカウントが無いか見ておくと確実。
- **`sessions` を空にしてから送る。** ログインの記録（IP・ブラウザ・ユーザーの対応）を本番へ持ち込まない。
  本番とは `secret_key_base` が違うので、Mac のクッキーは本番では使えない。それでも、記録そのものを渡さないほうがよい。
  Mac では、次にアクセスしたときに再ログインになる。
- **`bin/pull_accounts` を忘れない。** ConoHa でユーザーが変えたパスワード、管理者が変えた権限、新規登録は、DB の丸ごと上書きで消える。
  そこで、送る直前に本番の DB のコピーを `ssh`/`scp` で取り、`users`・`user_profiles` だけを Mac の DB に合流させる。
  - 合流の規則: `email_address` が鍵（id は食い違ってよい）。両方にいる人は `updated_at` が新しいほうの値にする。
    ConoHa にだけいる人は追加し、Mac にだけいる人はそのまま。`sessions` は取り込まない。
    動作確認用のアカウント（`preview-check@kobeengine.com`。`bin/pull_accounts` の `EXCLUDED_EMAILS`）は、本番にあっても取り込まない。
    取り込まないので、次に開発 DB を送って上書きすれば、本番から消える。
  - 取り込みから送信までの間に ConoHa で変わった分は消える。間を空けずに送る（気になるなら、`sudo systemctl stop k6` で止めてから取り込む）。
  - 取り込み前の開発 DB は `/var/folders/.../T/k6_dev_before_pull_accounts_*.sqlite3` に退避される（表示される）。
  - ConoHa に `sqlite3` コマンドが必要（`ssh` 先で `.backup` を使う）。無ければ `sudo apt install sqlite3`。
  - `users` や `user_profiles` に列を足したときは、`bin/pull_accounts` の `USER_COLUMNS`/`PROFILE_COLUMNS` も直す（列が違うと、取り込む前に止まる）。
  - 試験用に `--snapshot FILE`（取ってある本番のコピーから取り込む）と `--db FILE`（取り込み先を変える）がある。
- 注文・在庫など、ConoHa で増えた業務データ（ユーザー以外）は、コピーで上書きされる。コピー前に、Mac 側が最新であることを確認する。

### なぜ `assets:precompile` だけで完結するのか（`yarn build`を別途叩く必要がない理由）

Propshaftの`assets:precompile`タスクの中身は実はこれだけ（[propshaft](https://github.com/rails/propshaft) `lib/propshaft/railties/assets.rake`、2026-08-04時点でインストールされているv1.3.2で確認）。

```ruby
task precompile: :environment do
  Rails.application.assets.processor.process
end
```

Sprockets時代と違い、Propshaft自体はJS/CSSの変換（バンドル・トランスパイル）は一切しない。やっているのは「`config.assets.paths`（`app/assets/builds/`含む）にある出来上がったファイルにダイジェスト（内容ハッシュ）を付けて`public/assets/`へ配置し、`.manifest.json`に論理名→ダイジェスト付きファイル名の対応を書き出す」ことだけ。

実際のJS/CSSビルド（esbuild・Tailwind実行）は`jsbundling-rails`（v1.3.1）と`cssbundling-rails`（v1.4.3）が担当していて、この2つが`assets:precompile`タスクに前提条件としてフックしている（`jsbundling-rails`の`lib/tasks/jsbundling/build.rake`）。

```ruby
if Rake::Task.task_defined?("assets:precompile")
  Rake::Task["assets:precompile"].enhance(["javascript:build"])
end
```

（`cssbundling-rails`も同様に`css:build`をフック）。つまり`bin/rails assets:precompile`を叩くと、内部で

1. `yarn build`（`javascript:build`）
2. `yarn build:css`（`css:build`）
3. Propshaft本体のダイジェスト付与＋`public/assets/`配置＋manifest更新

の順で自動実行される。**だから`yarn build`/`yarn build:css`を手動で先に叩く必要はない**（叩いても実害はないが、`assets:precompile`が結局もう一度実行するだけの無駄な操作）。

`assets:precompile`自体を省略できないのは、上述の通りnginx（[config/nginx/k6.conf](config/nginx/k6.conf)）が`/assets/`をPumaを一切経由せず直接静的配信するため。nginxはRubyを実行しないので、開発環境のPropshaftのように「リクエスト時にその場でダイジェストを計算して返す」ということができず、`public/assets/`に実ファイルとして正しいダイジェスト付きファイルが物理的に存在している必要がある。

### `assets:clobber`は毎回やらなくていい（2026-08-04確認）

`assets:clobber`は`public/assets`（output_path）を丸ごと削除するだけ（propshaftの`processor.rb`: `FileUtils.rm_r(output_path)`）。一方`assets:precompile`は既存のダイジェスト付きファイルを消さず「まだ無いものだけ追加」する設計なので、`clobber`なしで毎回`precompile`するだけでも壊れない。

毎回`clobber`を挟むのはむしろ避けたほうがいい。デプロイ直前にサイトを開いていた人のブラウザには古いダイジェスト名（`application-旧hash.css`など）を参照したHTMLがキャッシュされていることがあり、`clobber`で物理ファイルごと消すと、その人はリロードするまで一時的にCSS/JSが崩れる。`precompile`だけなら新しいファイルが追加されるだけなので、この問題は起きない。

`public/assets`配下のファイル数が異常に増えてきた時のお掃除用途としてのみ使えば十分（2026-08-04時点で34件、特に問題なし）。

## 手動で `bin/rails` コマンドを叩くときの注意（RAILS_ENV）

サーバー上で `bin/rails` を単発で叩く（`assets:clobber`・`runner`・`console`など）ときは、**必ず `RAILS_ENV=production` を明示的に付ける**こと。

```bash
# NG: development環境として起動しようとして落ちる
bin/rails assets:clobber
# => Bundler::GemRequireError: ... cannot load such file -- debug/prelude

# OK
RAILS_ENV=production bin/rails assets:clobber
```

`RAILS_ENV` を指定しないと Rails はデフォルトの `development` として起動しようとする。`Gemfile` の `debug` gem は `group :development, :test` に入っており（[Gemfile](Gemfile)）、本番の `bundle install` ではこのグループを除外してインストールしているため、`development` として起動しようとした瞬間に `debug/prelude` が読み込めずに `Bundler::GemRequireError` で落ちる（2026-07-10に実際発生）。

「通常のデプロイ手順」内の `for kv in $(sudo systemctl show k6 --property=Environment ...)` を先にそのシェルで実行していれば `RAILS_ENV=production` も含めて読み込まれるはずだが、**新しくSSHし直した直後など、そのステップを飛ばしたシェルでは効いていない**。事故を避けるため、単発でRailsコマンドを叩くときは `for kv in ...` を実行済みかどうかによらず、常に `RAILS_ENV=production` を明示するのが安全。

## `git pull` が `.node-version` のローカル変更で止まったとき

```
error: Your local changes to the following files would be overwritten by merge:
	.node-version
Please commit your changes or stash them before you merge.
```

**原因:** サーバー上で `.node-version` を先に手で書き換えた（または `/var/www/k6` 内で `nodenv local <ver>` を実行した）ため、
リポジトリ側の更新と衝突している（2026-10-08に実際発生。書き換えた値は今回の更新と同じ `26.11.0` だった）。
`.node-version` / `.ruby-version` はリポジトリの内容が正なので、サーバー側の変更は捨てて構わない。

```bash
cd /var/www/k6
git status --short           # まず何が変更されているか確認する
git diff .node-version       # 中身も確認（古い値 or 更新後と同じ値のはず）

git restore .node-version    # 対象ファイルだけを名前で指定して戻す（古いgitなら git checkout -- .node-version）
git pull
cat .node-version            # 新しいバージョンになっていればOK
```

**`git restore .` / `git checkout .` / `git reset --hard` / `git clean` / `git stash -u` は使わない。**
サーバー側には、リポジトリに無い手元の変更が他にも残っていることがあり、一括で捨てると消えてしまう。2026-10-08時点で
`git status --short` に出ていたのは次の3つで、`.node-version` 以外は触らずに `git pull` できた。

| ファイル | 状態 | 扱い |
|---------|------|------|
| `.node-version` | 変更あり | 上の手順で戻す |
| `config/nginx/k6.conf` | 変更あり（サーバー側だけの設定） | **捨てない**。リポジトリ側は最初のコミット以降変更が無く、`git pull` では触られない |
| `public/stylesheets` | 未追跡 | そのまま。リポジトリに追跡ファイルが無く、`git pull` に無関係 |

`.node-version` 以外の追跡ファイルが `git pull` を止めるようになった場合は、一括で捨てず、`git diff <ファイル>` で
中身を見てから、そのファイルだけを個別に判断する。

## secret_key_base について

`config/master.key` は本番サーバーに置いていない。代わりに `k6.service` に直接 `Environment=SECRET_KEY_BASE=...` を埋め込んでいる（`sudo systemctl cat k6` で確認可能）。手動でRailsコマンドを叩く際は、上記の `for kv in ...` で同じ値をシェルに読み込む。

> シークレットをunitファイルに平文で書く方式はセキュリティ上あまり推奨されない（`systemctl show` や `/proc` から読める）。余裕があれば `EnvironmentFile=` + `.env`（パーミッション600）や `bin/rails credentials` + `master.key` への移行を検討。

## Node/yarn のセットアップ（初回 or `.node-version` 更新時のみ）

> 「通常のデプロイ手順」に統合済み（2026-08-04）。以下は詳細の補足。

`.node-version` が更新された場合、サーバー側で該当バージョンの Node を入れ直す必要がある。

```bash
NODENV_ROOT=/opt/anyenv/envs/nodenv /opt/anyenv/envs/nodenv/bin/nodenv install <バージョン>
NODENV_ROOT=/opt/anyenv/envs/nodenv /opt/anyenv/envs/nodenv/versions/<バージョン>/bin/npm install -g yarn
NODENV_ROOT=/opt/anyenv/envs/nodenv /opt/anyenv/envs/nodenv/bin/nodenv rehash
```

Node 22以降は `corepack` が同梱されないことがあるため、`corepack enable` ではなく `npm install -g yarn` で直接入れる。

## サービス確認・操作

```bash
sudo systemctl status k6
sudo systemctl cat k6          # unit定義の確認（環境変数など）
sudo systemctl restart k6
sudo journalctl -u k6 -f       # ログをtail
```

## Ubuntu のアップグレード（24.04 LTS → 26.04 LTS）

> 2026-11-10 時点の調査をもとにしたチェックリスト。**2026-11-30 に始めて、2026-12-01 に終えた**（下の「実績」）。
> 「(推測)」は公式情報ではなく、この構成からの見立て。「(未確認)」は画面や実機で確かめていない項目。

### 実績（2026-11-30 〜 12-01）

**経緯**

- 11/30 17:12 に再起動（事前の `full-upgrade` のあと）、17:14 に `sudo do-release-upgrade` を始めた。
- パッケージの入れ替えは **20 分ほど**で済んだ（17:39 ごろ）。
- ところが、途中で SSH が切れた。**最後の質問「Remove obsolete packages? 82 packages … Continue [yN]」で止まったまま**、
  `screen` の中で翌日まで待っていた。**そのため、アップグレード後の再起動もしていなかった**。
  - ファイルの上では 26.04 になっていて、k6 も動いていた。
  - ただ、カーネルは 24.04 のもの（6.8.0）のまま。
  - k6（Puma）は、古いライブラリをメモリに読み込んだまま動いていた。
    ログの「needrestart is suspended」は、サービスの再起動を後回しにしたという意味。
- 12/01 に nginx を入れ替えようとして、`apt install` が止まったことで気づいた。
  - `Could not get lock /var/lib/dpkg/lock-frontend. It is held by process … (resolute)` と出て止まった。
  - `resolute` はアップグレード本体のプロセス。
- 12/01 にしたこと:
  - 古いパッケージは消さずに（N）、再起動の質問も N と答えて、アップグレードを終えた。
  - Ruby が新しいライブラリで動くことを確かめた（下）。
  - `sudo reboot` した。
  - カーネルは `7.0.0-44-generic` になり、k6・nginx は自動で立ち上がった。
- 次回は、**`do-release-upgrade` が「再起動して終わり」まで進んだことを確かめる**。
  - `sudo screen -ls` に `ubuntu-release-upgrade-screen-window` が残っていないこと。
  - `uptime` で、アップグレードのあとに再起動していること。

**残っていたアップグレードの画面の扱い方**（12/01 に実際にしたこと）

```bash
ps -o pid,etime,cmd -p <lock を持っているプロセス番号>   # resolute なら、アップグレード本体が残っている
uptime                                                    # アップグレード後に再起動しているか
sudo screen -ls                                           # ubuntu-release-upgrade-screen-window が残っているか
sudo screen -x <番号>                                     # その画面に戻る
sudo tail -n 60 /var/log/dist-upgrade/screenlog.0         # 画面の内容（別のタブで見る）
```

- アップグレードの `screen` は、`Ctrl+A` の操作が効かない（遡って見る・抜けるができない）。
  - 画面の内容は、`screenlog.0` で見る。
  - 抜けるときは、別のタブで `sudo screen -d <番号>` を実行する。
- **その画面でマウスのホイールを使わない**。↑↓キーとして、質問の答えの欄に入ってしまう。
  - 入ってしまったら、Enter を押す前に `Ctrl+U` で消す。
- アップグレード本体のプロセスを kill しない（パッケージが中途半端に残る）。

**途中の質問と、画面のこと**

- 途中の質問は、**基本は既定のまま**答えた。
  - あとで確かめるつもりだった答えが、iTerm2 で SSH をつなぎ直したら画面から消えていた。
  - そのため、個々の答えの細かいところは曖昧。
  - 次回は、答えを手元にメモしながら進める。
- **iTerm2 が「代替画面」のまま残った**（2026-12-01 に気づいた）。
  - 症状: つなぎ直したあと、マウスのホイールで画面がスクロールせず、コマンドの入力履歴が動く。
    代替画面では、iTerm2 がホイールを ↑↓キーとして送るため。
  - 原因: `do-release-upgrade` は `screen` の中で動く（代替画面を使う）。その途中で SSH が切れたので、
    「元の画面に戻して」の合図が届かなかった。そのまま同じタブでつなぎ直したので、代替画面を引き継いだ。
    途中の答えが遡れなかったのも同じ理由(推測)。代替画面に出た内容は、iTerm2 の履歴に残らない。
  - 直し方: `tput rmcup` で直った。効かなければ `reset`（画面は消えるが、接続は切れない）。
    `tput rmcup` で戻った元の画面には、アップグレードを始めたときの出力が残っていた。
  - 防ぎ方: 切れたら新しいタブでつなぎ直す。
- 画面が消えても、ログは `/var/log/dist-upgrade/` に残る。
  - `main.log` は全体の流れ。
  - `apt-term.log` は apt の出力で、設定ファイルの質問もここに出る。
  - `screenlog.0` は screen の画面の記録。
- 設定ファイルの質問は、次のようにして見直せる。

  ```bash
  sudo grep -n -A3 "Configuration file" /var/log/dist-upgrade/apt-term.log
  ```
- 何と答えたかは、ログには残らない。置き換えたかどうかは、横にできたファイルで分かる（下の `cloud.cfg`）。
- **設定ファイルを置き換えるか聞かれたのは `/etc/cloud/cloud.cfg`（cloud-init）だけ**だった。
  - `/etc/nginx/nginx.conf`、`/etc/ssh/sshd_config` は聞かれなかった（今の設定のまま）。
  - `cloud.cfg` は、**新しい版に置き換わった**。
    - 横に `/etc/cloud/cloud.cfg.dpkg-old` がある（511 バイト、2024-07-08）。これが ConoHa が作った元のもの。
    - `.dpkg-old` は「置き換えた」、`.dpkg-dist` は「今のものを残した」のしるし。
  - 元の設定と、新しい版（Ubuntu 標準）との違い:
    - 元の設定は、情報の読み先を `datasource_list: [ConfigDrive]` に固定していた。新しい版は固定せず、自動で探す。
    - 元の設定は `disable_root: false` だった。
    - 元の設定は、動かす処理（モジュール）の一覧が短かった。
  - 違いのうち、増えた処理や `disable_root` は、新しいサーバーとして最初に起動したときにしか効かない(推測)。
    気をつけるのは、読み先が変わってサーバーの ID が変わり、新しいサーバーと思い込まれること。
    そうなると、SSH のホスト鍵の作り直しなどが起きる(推測)。
  - 確かめた結果、新しい版のままで問題なかった。何も戻していない。

    ```bash
    cloud-init status --long
    ```
    - `detail: DataSourceConfigDrive` と出た。読み先は今までどおり ConfigDrive。
    - `errors: []` だった。
    - `extended_status: degraded done` と出るのは、ConoHa が渡す設定に古い書き方（`chpasswd.list`）があるという警告（DEPRECATED）。エラーではない。

    ```bash
    ls -l /var/lib/cloud/instance /var/lib/cloud/instances/
    ```
    - `instances/` の中のフォルダーは1つだけで、日付は 2025-08-06（サーバーを作った日）のまま。サーバーの ID は変わっていない。

    ```bash
    cat /etc/cloud/cloud.cfg.d/90_dpkg.cfg
    ```
    - 読み先の候補は Ubuntu 標準の一覧（`NoCloud, ConfigDrive, OpenNebula, ... , None`）で、ConfigDrive は2番目。
    - 1番目の NoCloud は、そのための設定やディスクが無いと使われない。実際に ConfigDrive が選ばれていたので、固定（`99-conoha.cfg`）は不要。
  - もし読み先が変わってしまったら、元のファイルを丸ごと戻さずに、`/etc/cloud/cloud.cfg.d/99-conoha.cfg` に
    `datasource_list: [ConfigDrive]` の1行を置いて固定する。
- **Ruby の入れ直しは不要**だった。
  - 確かめたのは 12/01 の再起動の前で、新しく起動した Ruby で、新しいライブラリでも動くことを見た。
    - 動いている Puma は古いライブラリを読み込んだままなので、画面が開けても確かめたことにならない。
    - 新しく Ruby を起動して確かめる。
  - Ruby は 4.0.10、OpenSSL は 3.5.5（26.04 のもの）だった。
  - `rails runner` は、`k6.service` の環境変数（`SECRET_KEY_BASE` など）を読み込まないと、
    `Missing secret_key_base` で落ちる。ライブラリの問題ではない。

  ```bash
  RB=/opt/anyenv/envs/rbenv/versions/$(cat /var/www/k6/.ruby-version)/bin
  $RB/ruby -v
  $RB/ruby -ropenssl -rpsych -e 'puts OpenSSL::OPENSSL_LIBRARY_VERSION'
  cd /var/www/k6
  for kv in $(sudo systemctl show k6 --property=Environment | sed 's/^Environment=//'); do export "$kv"; done
  RAILS_ENV=production $RB/bundle exec rails runner 'puts User.count'   # アプリと gem を全部読み込んで、ユーザー数を出す
  ```
- **再起動のあとは、`sudo apt update` が要った**。
  - アップグレードのあと、パッケージの一覧が古いままだった。そのため `apt list '?obsolete'` が 1481 個中 1237 個を「古い」と出した。
  - `apt update` のあとは 41 行（40 個前後）になった。
- 古いパッケージ（`apt list '?obsolete'`）と、`apt autoremove` で消せるものは、**まだ消していない**。
  - 消せるものには、24.04 の古いライブラリ（`libicu74`・`libxml2`・`python3.12`・`libmysqlclient21` など）や、古いカーネル（6.8.0-149）が入っている。
  - k6 の Ruby や gem が使っていないかを確かめてから消す。

### 判断の前提

- **急がない。** 24.04 LTS の標準サポートは 2029 年 4 月まで。
- 24.04 → 26.04.1 のアップグレード経路は 2026-09-30 に解禁済み（`-d` オプション不要）。
  `/etc/update-manager/release-upgrades` が `Prompt=lts` なら、`sudo do-release-upgrade` で上がる。
- k6 は**止まる**（30〜60 分見込み）。深夜か休日に、利用者へ周知してから行う。
- 作業中は**本番データを更新しない**。Mac からの DB コピーもしない（ロールバックで失うデータを増やさないため）。
- 代案: 26.04 の新しいサーバーを立てて組み直し、確認してから切り替える方法もある。やり直しは利くが、nginx・HTTPS・systemd・rbenv などをすべて作り直す手間がかかる。

### 事前チェックリスト

- [ ] **ConoHa でスナップショット（イメージ保存）を取る**（コントロールパネルのメニュー名は未確認）
- [ ] 設定とデータを Mac に退避する

  ```bash
  # ConoHa 側: root 所有のファイルをまとめる
  sudo tar czf /tmp/k6-etc-backup.tgz /etc/letsencrypt /etc/nginx /etc/systemd/system/k6.service /etc/ufw
  cp /var/www/k6/storage/production.sqlite3 /tmp/production.sqlite3.backup

  # Mac 側
  mkdir -p ~/backup/conoha-20261110 && cd ~/backup/conoha-20261110
  scp kobeengine@kobeengine.com:/tmp/k6-etc-backup.tgz kobeengine@kobeengine.com:/tmp/production.sqlite3.backup .
  ```
  （`k6.service` には `SECRET_KEY_BASE` が入っている。退避したファイルの置き場に注意）
- [ ] 24.04 を最新にして再起動する: `sudo apt update && sudo apt full-upgrade && sudo reboot`
- [ ] 追加リポジトリ（PPA など）が無いか確認し、あれば外す（アップグレード失敗の典型的な原因）: `ls /etc/apt/sources.list.d/`
- [ ] ディスクの空き（数 GB 以上）: `df -h / /boot`
- [ ] 今のバージョンを控える（上がったあとの比較用）

  ```bash
  lsb_release -d; uname -r
  # k6.service は rbenv のシム経由（ExecStart=/opt/anyenv/envs/rbenv/shims/bundle）で動く。
  # Ruby の版は、WorkingDirectory(/var/www/k6)の .ruby-version で決まる
  cd /var/www/k6 && cat .ruby-version
  /opt/anyenv/envs/rbenv/shims/ruby -v                  # サービスと同じ解決。.ruby-version と同じ版になること
  sudo systemctl cat k6 | grep -E 'ExecStart|RBENV'     # ExecStart がシム経由か。RBENV_VERSION が固定されていないか
  nginx -v; openssl version; sqlite3 --version
  sudo systemctl status k6 --no-pager | head -5
  sudo certbot certificates
  sudo ufw status
  ```
- [ ] **予行演習（推奨）**: スナップショットから複製サーバーを作り、そちらで先に上げて k6 が動くか確認する（ConoHa での複製手順は未確認）
- [ ] 同じサーバーに他のアプリ（k5 など。`/var/www/k5`、`k5.service`）が残っていれば、それも確認対象にする
- [ ] 経路の確認: `sudo do-release-upgrade -c` で 26.04.1 が出ること
- [ ] **ファイアウォールは 2 層**（ConoHa のセキュリティグループ **と** サーバー内の ufw。片方だけでは通らない）。
      SSH が切れたときの予備として、`do-release-upgrade` が使う **1022/tcp を両方で一時的に開ける**
- [ ] ConoHa のコンソール（VNC）から入れることを確認する（SSH が切れたときの最後の手段）

### 当日の手順

```bash
sudo do-release-upgrade
```

- SSH 経由だと、自動で `screen` の中で動き、予備の sshd がポート 1022 で起動する。
- 設定ファイルの扱いを聞かれたら、`/etc/nginx/nginx.conf`・`/etc/ssh/sshd_config` などは**「今のものを残す」**を選び、あとで差分を見る。
  （k6 の `/etc/nginx/conf.d/k6.conf` はパッケージの管理外なので、上書きされない）
- 「サービスを再起動してよいか」は Yes。「不要なパッケージを削除するか」は、動作確認が済むまで No。
- 終わったら再起動する。**別のターミナルから新しく SSH で入れること**を、すぐ確認する。

### アップグレード後のチェックリスト

- [ ] OS が上がっている: `lsb_release -d`（26.04 LTS）
- [ ] 一時的に開けた **1022/tcp を、ConoHa のセキュリティグループと ufw の両方で閉じる**。ufw に 22・80・443 が残っている: `sudo ufw status`
- [ ] **Ruby と gem(推測)**: rbenv でビルドした Ruby とネイティブ拡張の gem（sqlite3・puma など）が、OpenSSL（26.04 では 3.5 系。2026-12-01 の実機は 3.5.5）などのシステムライブラリを使っているため、動かなくなる可能性がある

  ```bash
  # k6.service が使う Ruby（rbenv のシムが .ruby-version から決める版）の実体
  RB=/opt/anyenv/envs/rbenv/versions/$(cat /var/www/k6/.ruby-version)/bin
  /opt/anyenv/envs/rbenv/shims/ruby -v    # 「version is not installed」と出たら、下の入れ直しへ
  $RB/ruby -v
  $RB/ruby -ropenssl -e 'puts OpenSSL::OPENSSL_LIBRARY_VERSION'
  cd /var/www/k6 && RAILS_ENV=production $RB/bundle exec rails -v   # RAILS_ENV を忘れない（上の注意）
  ```
  動かなければ、ビルドに必要なパッケージを入れて Ruby を入れ直し、gem を作り直す:
  ```bash
  sudo apt install -y build-essential libssl-dev libyaml-dev libffi-dev zlib1g-dev libreadline-dev libsqlite3-dev
  RBENV_ROOT=/opt/anyenv/envs/rbenv /opt/anyenv/envs/rbenv/bin/rbenv install -f $(cat /var/www/k6/.ruby-version)
  cd /var/www/k6 && $RB/bundle pristine
  ```
  - `k6.service` の `ExecStart` は `/opt/anyenv/envs/rbenv/shims/bundle`（シム）なので、Ruby の版は `.ruby-version` に従う。
    unit の書き換えは要らない（版を固定したパスを書いた古いメモもあるので注意。2026-11-10 に実機で確認）。
  - 版が固定されていないか: `sudo systemctl cat k6` に `RBENV_VERSION` や `versions/x.y.z` が出ていたら、`.ruby-version` に従わないので直す。
- [ ] Node/yarn(推測): `node -v`、`yarn -v`（PATH は「通常のデプロイ手順」と同じ）。Node は単体のバイナリなので、通常は問題ない
- [ ] k6: `sudo systemctl status k6`、`sudo journalctl -u k6 -n 50`
- [ ] nginx: `sudo nginx -t`、`sudo systemctl status nginx`
- [ ] **HTTPS**: `sudo certbot certificates`、`sudo certbot renew --dry-run`、`sudo systemctl status certbot.timer`
- [ ] **sudo が `sudo-rs` に変わった**: `sudo -V`、`sudo -l`。`/etc/sudoers` と `/etc/sudoers.d/` に独自設定があれば、`sudo-rs` が対応しているか確認する。
      旧来の sudo は `sudo.ws` という名前で残る
- [ ] **coreutils の一部が Rust 版になった**（`cp` `mv` `rm` は GNU のまま）。「通常のデプロイ手順」を一通りリハーサルして、スクリプトの挙動に差がないか確認する
  （`git pull` → `for kv in $(sudo systemctl show k6 ...)` → `assets:precompile` → `restart`）
- [ ] **SSH の鍵**: OpenSSH 10.2 で DSA 鍵が使えなくなった。`ssh kobeengine@kobeengine.com` で入れること（ed25519・RSA なら問題ない）
- [ ] アプリの動作: ログイン、取引台帳、注文部品詳細、在庫メンテナンス、帳票（Excel）の出力
- [ ] 時刻: `timedatectl`（既存の環境は `systemd-timesyncd` のまま。`chrony` への切り替えは新規インストールだけ）
- [ ] スナップショットと退避ファイルは、1〜2 週間は残してから消す
- [ ] この節に実績を追記する

### ロールバック

問題が出て直せないときは、**ConoHa のスナップショットから復元**する。スナップショット以降の本番データ（作業中に更新したもの）は戻らないので、
作業中は本番データを更新しない（上の「判断の前提」）。復元後は、サービスと HTTPS の状態を確認する。

### 参考（公式）

- [Upgrades from Ubuntu 24.04 LTS to Ubuntu 26.04.1 LTS now enabled](https://discourse.ubuntu.com/t/upgrades-from-ubuntu-24-04-lts-to-ubuntu-26-04-1-lts-now-enabled/88502)
- [Ubuntu 26.04 LTS summary - Ubuntu release notes](https://documentation.ubuntu.com/release-notes/26.04/summary-for-lts-users/)
- [What's new in security for Ubuntu 26.04 LTS?](https://ubuntu.com/blog/ubuntu-26-04-lts-security-updates)
- [Rust-coreutils 0.10 now available for Ubuntu 26.04 LTS](https://discourse.ubuntu.com/t/rust-coreutils-0-10-now-available-for-ubuntu-26-04-lts/88120)

## nginx を nginx.org の安定版（1.30 系）に入れ替える

> 2026-11-30 時点の調査をもとにした手順。**2026-12-01 に実施済み**（1.28.3 → 1.30.8。下の「実績」）。手順は実績に合わせて直してある。
> 「(推測)」は公式情報ではなく、この構成からの見立て。「(未確認)」は画面や実機で確かめていない項目。

### 実績（2026-12-01）

- Ubuntu 版 1.28.3 から、nginx.org の stable **1.30.8** に入れ替えた。
  - nginx が止まっていたのは、`apt install nginx` から `systemctl start nginx` までの数分。
- 事前に、使っていない k5 を片づけた（入れ替えとは別の作業として先に）。
  - `sites-enabled/k5.conf` のリンクを消して、`nginx -t` と `reload` をした。
    - k5 の設定は 3000 番だけで、k6 の 80 番・443 番とは無関係だった。
    - 本体の `sites-available/k5.conf` は残してある。
  - `sudo systemctl disable --now k5` で、k5 を止めて、自動で立ち上がらないようにした。
    - `/var/www/k5` と `k5.service` は残してある。
- **想定と違ったこと**
  - `~/.gnupg` が無く、鍵の確認の `gpg` が `Fatal: … .gnupg: directory does not exist!` で止まった。
    - `mkdir -m 700 ~/.gnupg` で直った。
    - 鍵のファイル（8538 バイト）は、その前の `curl | gpg --dearmor` で正しく作れていた。
    - 鍵は3つ入っていた。`573BFD6B…`（2027-05-24 まで）、`8540A6F1…`、`9E9BE90E…`。
  - **`apt install nginx` で、Ubuntu 版の `nginx-common` が外れた時点で nginx が止まった**（`inactive`）。
    nginx.org 版は、入れ終わっても自分では起動しなかった。
  - **`/etc/nginx/nginx.conf` が、何も聞かれずに nginx.org 版に置き換わった**。
    - `Installing new version of config file /etc/nginx/nginx.conf…` と出た。
    - 置き換わった版は `user nginx;` で、`sites-enabled/` を読まない。
    - 原因(推測): Ubuntu 版の `nginx.conf` は入れたときのまま（手を加えていない）だった。そのため、dpkg が質問せずに置き換えた。
    - `mime.types`・`fastcgi_params`・`/etc/logrotate.d/nginx`・`/etc/default/nginx`・`/etc/init.d/nginx` も同じく置き換わった。
  - 直し方: **事前に取った `nginx-etc-before.tgz` から `nginx.conf` だけを戻して**、`nginx -t` を確かめてから `start` した。
    - nginx.org 版は `nginx.conf.nginx-org` として残してある。
    - 戻した `nginx.conf` は、Ubuntu 版の `include /etc/nginx/modules-enabled/*.conf;` と `sites-enabled/*` を含んでいる。
      どちらも中身が空のままで、`nginx -t` は通った。
- 入れ替え後の確認（すべて問題なし）:
  - `systemctl is-active nginx` は `active`、`is-enabled` は `enabled`、`nginx -t` も通った。
  - `ps -o user= -C nginx` は、`root` 1つと `www-data` 3つだった。
  - `error.log` は空だった。
    `k6_error.log` には、入れ替えの前から外部の探り（存在しない `.js.map` などへのアクセス）の 404 が出ているだけだった。
  - `sudo certbot renew --dry-run` は成功した。
  - システム管理の画面の nginx は `1.30.8` になった。
- ログの回転（`/etc/logrotate.d/nginx`）は、nginx.org 版のまま使う。
  - 中身: `daily`・`rotate 52`・`create 640 nginx adm`、`postrotate` で `kill -USR1`。
  - Ubuntu 版との違い: Ubuntu 版は `rotate 14` で、新しいファイルの持ち主が `www-data` だった。
  - ログを書くのは nginx の親プロセス（root）。ログを開き直すときに、持ち主を `www-data` に直す(推測)。
  - 翌日以降に `ls -l /var/log/nginx/k6_access.log*` を見て、回転したあとも書かれていることを確かめる(未確認)。
- ファイアウォール（ufw）も見直した（`sudo ufw status`）。
  - Ubuntu のアップグレードで一時的に開ける予定だった 1022 番は、ufw に無かった。
  - 昔の名残の **`3001/tcp` の許可があったので、消した**。
    - `sudo ss -ltnp | grep -E ':3001\b'` で、何も待ち受けていないことを確かめた。
    - そのうえで、`sudo ufw delete allow 3001/tcp` を実行した。IPv4 と IPv6 の両方が消えた。
  - 残っているのは、`OpenSSH`・`Nginx HTTP`（80 番）・`443/tcp` だけ（IPv4・IPv6）。
  - ConoHa 側のセキュリティグループにあった **3000 番（k5）と 3001 番の許可も、コントロールパネルで消した**（2026-12-01）。
    - ConoHa が用意している標準のグループ（`IPv4v6-SSH` は 22 番、`IPv4v6-Web` は 80・443 番）は、ルールを変えられない。
    - 独自のポートは、自分で追加したグループのルールにある。
    - 1022 番の許可は、ConoHa 側にも無かった。アップグレードのために開けた 1022 番は、ufw と ConoHa の両方で閉じていることを確かめた。
  - `Nginx HTTP` は、Ubuntu 版の nginx が置いた ufw のアプリ定義（`/etc/ufw/applications.d/nginx`）の名前。
    - Ubuntu 版の `nginx-common` は外した（remove）だけで、purge していない。そのため、定義のファイルは残っている。
    - **`sudo apt purge nginx-common` や `sudo apt autoremove --purge` をすると、この定義が消えるかもしれない**(推測)。
      - 許可は 80 番の数字で覚えているので、通信は止まらない(推測)。
      - ただ、あとで名前を指定して ufw の設定を変えるときに、エラーになるおそれがある。
    - purge するなら、先に `sudo ufw allow 80/tcp` を足してから、`sudo ufw delete allow 'Nginx HTTP'` で数字のルールに置き換える。

### 判断の前提

- **先に Ubuntu を 26.04 に上げる**（上の「Ubuntu のアップグレード」）。
  - 26.04 の Ubuntu 版 nginx は 1.28.3 なので、1.30 系にするには、どちらにしても nginx.org の apt リポジトリから入れる。
  - 24.04 のまま入れ替えると、OS を上げる前に、足したリポジトリを外す必要がある。入れ替えと確認を2回することになる。
- nginx.org の stable は 2026-11-30 時点で **1.30.8**（2026-11-23。CVE-2026-132779 の修正入り）。当日に [nginx.org](https://nginx.org/) で最新の版を確かめる。
- nginx.org は Ubuntu 22.04 jammy・24.04 noble・26.04 resolute 用のパッケージを出している（x86_64・aarch64）。
- Ubuntu 版の nginx は、版の番号（24.04 は 1.24.0、26.04 は 1.28.3）は変わらなくても、Ubuntu が安全上の修正を足し続けている。
  入れ替えは、安全のためにどうしても必要というより、新しい版の機能や本家の修正を早く使うためのもの。
- nginx の再起動の間だけ k6 に繋がらない（数秒〜数分）。うまく動かないときに戻す時間も見込んで、利用者が少ない時間に行う。

### Ubuntu 版と nginx.org 版の違い（入れ替えで気をつけるところ）

| 項目 | Ubuntu 版 | nginx.org 版 |
|------|-----------|--------------|
| パッケージ | `nginx` と `nginx-common`、モジュールは `libnginx-mod-*` | `nginx` ひとつ。モジュールは `nginx-module-*` |
| 動かすユーザー | `www-data` | `nginx`（`nginx.conf` の `user`） |
| 設定の読み込み | `conf.d/*.conf` と `sites-enabled/*`、`modules-enabled/*.conf` | `conf.d/*.conf` だけ |
| 最初から入る設定 | `sites-enabled/default`（80番） | `conf.d/default.conf`（80番） |

- **動かすユーザー（推測）**: nginx は、`/var/www/k6/public` のアセットを読み、Puma のソケット（`/var/www/k6/tmp/sockets/puma.sock`）に書き込む。
  今の権限は `www-data` 向けにしてあるはずなので、`nginx.conf` は **`user www-data;` のまま**にする（`nginx` ユーザーに変えると 403 や 502 になるおそれ）。
- **読み込まれなくなる設定**: nginx.org 版の `nginx.conf` に置き換わると、`sites-enabled/` は読まれない。k6 の設定（`conf.d/k6.conf`）は読まれるが、
  certbot が HTTPS の設定を `sites-enabled/` 側に書いていると、HTTPS が止まる。事前に、どのファイルに何があるかを控える（下の事前チェック）。
- **80番の取り合い**: nginx.org 版が `conf.d/default.conf` を置くと、80番の既定のサーバーがぶつかったり、HTTP→HTTPS の転送が効かなくなったりする（推測）。
  入れたあとに中身を見て、要らなければ `default.conf.disabled` に名前を変える。
- **Ubuntu 版のモジュール**: `modules-enabled/` に Ubuntu 版のモジュールがあると、入れ替え後に `nginx -t` が失敗する（Ubuntu 版の `.so` が消えるため。推測）。
  `nginx.conf` に Ubuntu 版の `include /etc/nginx/modules-enabled/*.conf;` が残っていたら外す。

### 事前チェックリスト

- [ ] Ubuntu が 26.04 になっていて、k6・nginx・HTTPS が動いている（上の「アップグレード後のチェックリスト」が済んでいる）
- [ ] **ConoHa でスナップショットを取る**（OS のアップグレードのときと同じ）
- [ ] 今の nginx の状態を控える（入れ替え後の比較と、戻すときに使う）

  ```bash
  nginx -v
  dpkg -l | grep -i nginx                      # 入っている Ubuntu 版のパッケージ（nginx・nginx-common・libnginx-mod-* など）
  ls -l /etc/nginx/conf.d /etc/nginx/sites-enabled /etc/nginx/modules-enabled
  grep -nE '^\s*(user|include)' /etc/nginx/nginx.conf
  sudo nginx -T > ~/nginx-T-before.txt 2>&1    # 実際に読み込まれている設定の全部
  grep -nE 'listen|server_name|ssl_certificate' ~/nginx-T-before.txt
  sudo tar czf ~/nginx-etc-before.tgz /etc/nginx
  ls -l /var/www/k6/tmp/sockets/puma.sock      # ソケットの持ち主・グループ（nginx が書き込めるか）
  ```
- [ ] Mac に退避する: `scp kobeengine@kobeengine.com:nginx-etc-before.tgz kobeengine@kobeengine.com:nginx-T-before.txt ~/backup/`
      （`sudo tar` で作った `.tgz` は root の持ち物だが、誰でも読めるのでコピーできる）
- [ ] 他のアプリ（k5 など）の設定も nginx にあれば、それも確認対象にする

### 当日の手順

1. nginx.org のリポジトリを足す（[nginx: Linux packages](https://nginx.org/en/linux_packages.html) の Ubuntu の手順。当日にページと見比べる）

   ```bash
   sudo apt install curl gnupg2 ca-certificates lsb-release ubuntu-keyring
   mkdir -m 700 -p ~/.gnupg    # これが無いと、下の gpg の確認が「directory does not exist」で止まる（2026-12-01）
   curl https://nginx.org/keys/nginx_signing.key | gpg --dearmor \
       | sudo tee /usr/share/keyrings/nginx-archive-keyring.gpg >/dev/null
   gpg --dry-run --quiet --no-keyring --import --import-options import-show /usr/share/keyrings/nginx-archive-keyring.gpg
   ```
   出力に、ページに書いてある鍵の指紋（2026-11-30 時点で `573BFD6B3D8FBC641079A6ABABF5BD827BD9BF62`）があることを確かめる。**違ったら先に進まない。**

   ```bash
   # stable（安定版）のリポジトリ。mainline ではない
   echo "deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] \
   https://nginx.org/packages/ubuntu `lsb_release -cs` nginx" \
       | sudo tee /etc/apt/sources.list.d/nginx.list
   # Ubuntu 版より nginx.org 版を優先する
   echo -e "Package: *\nPin: origin nginx.org\nPin: release o=nginx\nPin-Priority: 900\n" \
       | sudo tee /etc/apt/preferences.d/99nginx
   sudo apt update
   apt policy nginx     # 候補（Candidate）が nginx.org の 1.30.x になっていること
   ```

2. 入れ替える（**ここで nginx が止まる**。3・4 のコマンドを手元に用意してから始める）

   ```bash
   sudo apt install nginx
   ```
   - 2026-12-01 は、`Upgrading: nginx`、`REMOVING: nginx-common` だった。
   - `nginx-common` が外れた時点で nginx が止まり、nginx.org 版は起動しなかった。
   - **`nginx.conf` は何も聞かれずに nginx.org 版に置き換わった**（実績）。次の 3 で、元のものに戻す。

3. `nginx.conf` を元に戻して、設定を確かめる

   ```bash
   sudo cp /etc/nginx/nginx.conf /etc/nginx/nginx.conf.nginx-org                # nginx.org 版を見比べ用に残す
   sudo tar xzf ~/nginx-etc-before.tgz -C / etc/nginx/nginx.conf                # 元の nginx.conf だけを戻す
   [ -f /etc/nginx/conf.d/default.conf ] && sudo mv /etc/nginx/conf.d/default.conf /etc/nginx/conf.d/default.conf.disabled
   nginx -v                                   # 1.30.x
   grep -nE '^\s*(user|include)' /etc/nginx/nginx.conf
   ls -l /etc/nginx/conf.d
   sudo nginx -t
   ```
   - `user` が `www-data` であること。
   - `include` に `conf.d/*.conf` があること。
   - `conf.d/default.conf` は、nginx.org 版の既定の 80 番のサーバー。
     - `k6.conf` より先に読まれる。
     - IP で来たアクセスに、nginx の歓迎ページが出るようになる(推測)。
     - 使わないので、名前を変えて止める。
   - `sudo nginx -T` の結果を、事前に控えた `~/nginx-T-before.txt` と見比べる（`listen`・`server_name`・`ssl_certificate` が同じか）。

4. 動かす（2 で止まっているので `start`。止まっていなければ `restart`）

   ```bash
   sudo systemctl start nginx
   systemctl is-active nginx; systemctl is-enabled nginx    # active / enabled（再起動後も自動で起動する）
   ps -o user= -C nginx | sort | uniq -c                    # root が1つと www-data がいくつか
   ```

### 入れ替え後のチェックリスト

- [ ] k6 を開ける。ログイン、注文部品詳細、帳票（Excel）の出力
- [ ] 画面のスタイルが当たっている（`/assets/` を nginx が直接配信している）
- [ ] システム管理の画面の nginx が 1.30.x になっている
- [ ] エラーが出ていない: `sudo tail -n 50 /var/log/nginx/k6_error.log /var/log/nginx/error.log`
- [ ] **HTTPS**: `sudo certbot renew --dry-run`、`sudo systemctl status certbot.timer`
- [ ] ログの回転: `cat /etc/logrotate.d/nginx`（nginx.org 版に置き換わる。実績を参照）
- [ ] サーバーを再起動しても nginx と k6 が立ち上がる（できれば）
- [ ] この節に実績を追記する

### このあとの更新と、次の Ubuntu のアップグレード

- nginx の更新は、ふだんの `sudo apt update && sudo apt upgrade` で、nginx.org の stable の新しい版が入る。
  - 今の `nginx.conf` は、nginx.org 版とは中身が違う（元の Ubuntu 版に戻したため）。
    そのため、nginx.org が `nginx.conf` を変えた版を出すと、置き換えるか聞かれるはず(推測)。**N（今のものを残す）**と答える。
  - アップグレードのあとは、念のため `grep -n '^user' /etc/nginx/nginx.conf` で `www-data` のままかを見る。
- stable の系列が変わる（1.30 → 1.32 など。例年4月ごろ）と、`apt upgrade` でそのまま上がる。上がったら、上の「入れ替え後のチェックリスト」で確かめる。
- 次に Ubuntu を上げるときは、事前に `/etc/apt/sources.list.d/nginx.list` を外す（上の「Ubuntu のアップグレード」の事前チェックリストにある、追加リポジトリの扱い）。

### ロールバック

うまく動かず、直せないとき（未確認）:

```bash
sudo rm /etc/apt/sources.list.d/nginx.list /etc/apt/preferences.d/99nginx
sudo apt update
sudo apt remove nginx
sudo apt install nginx                       # Ubuntu 版に戻る
sudo tar xzf ~/nginx-etc-before.tgz -C /     # /etc/nginx を入れ替え前に戻す
sudo nginx -t && sudo systemctl restart nginx
```

それでも戻らなければ、ConoHa のスナップショットから復元する。

### 参考（公式）

- [nginx: Linux packages](https://nginx.org/en/linux_packages.html)
- [nginx news](https://nginx.org/)
- [Ubuntu Packages: resolute (26.04 LTS) nginx](https://packages.ubuntu.com/resolute/nginx)
