# frozen_string_literal: true

# Access DB 部品明細 → k6 orderparts インポートスクリプト
# 使い方: bin/rails runner db/import/import_orderparts.rb
#   DRY_RUN=1 bin/rails runner db/import/import_orderparts.rb   … 何も変えずに、消す行（Access に無い行・二重に入れた行）を表示する
#   MAX_DELETE=件数 bin/rails runner db/import/import_orderparts.rb … その行を、既定の50件より多く消すとき
#
# Access で消された明細は、取り込み（upsert）では k6 から消えない。そこで取り込みのあと、Access に無い行（Access の最大ID以下のもの）を
# 論理削除する（db/import/prune_missing.rb。在庫台帳と同じ。k6 で後から足した行＝IDが Access の最大より大きい行は消さない）。
# 同じ取引を k6 でも Access でも入れていると、取り込みのあと、同じ部品が2行並ぶ（ID が違うので上書きされない）。
# そこで取り込みのあと、Access に同じ取引・部品・順の行がある、k6 だけの行を論理削除する（Access が正。db/import/duplicate_orderparts.rb 参照）。

require "csv"
require "open3"
require Rails.root.join("db/import/duplicate_orderparts").to_s
require Rails.root.join("db/import/prune_missing").to_s

MDB_FILE = Rails.root.join("db/access/fsdb.mdb").to_s
TABLE    = "部品明細"

MOJIBAKE_MAP = {
  "?梶@"  => "㈱",
  "?鞄?"  => "㈱",
  "?鰍ﾖ"  => "へ",
  "?鰍ﾉ"  => "に",
  "?ｱ"   => "﨑"
}.freeze

def fix_mojibake(str)
  return str unless str
  MOJIBAKE_MAP.reduce(str) { |s, (bad, good)| s.gsub(bad, good) }
end

COLUMN_MAP = {
  "PartID"      => "id",
  "OderID"      => nil,
  "MNo"         => "mno",
  "SNo"         => "sno",
  "Mark"        => nil,
  "ItemNo"      => "itemno",
  "CORDNo"      => "cordno",
  "Kzaiko"      => "kzaiko",
  "PartNo"      => "partno",
  "Info"        => "info",
  "Qty"         => "qty",
  "bQty"        => "bqty",
  "Unit"        => "unit",
  "UnitPD"      => "unitpd",
  "UnitPI"      => "unitpi",
  "UnitPI2"     => "unitpi2",
  "IRate"       => "irate",
  "TotalA"      => "totala",
  "Total2"      => "total2",
  "Ndate"       => "ndate",
  "UnitWeight"  => "unitweight",
  "TotalWeight" => "totalweight",
  "SpecName"    => nil,
  "Updata"      => "updated_at"
}.freeze

DATE_COLS     = %w[ndate].freeze
DATETIME_COLS = %w[updated_at].freeze

def parse_datetime(str)
  return nil unless str
  begin
    DateTime.strptime("#{str} +0900", "%m/%d/%y %H:%M:%S %z")
  rescue ArgumentError
    begin
      Date.strptime(str, "%m/%d/%y")
    rescue ArgumentError
      nil
    end
  end
end

csv_data, stderr, status = Open3.capture3(
  { "LANG" => "ja_JP.UTF-8" },
  "mdb-export", MDB_FILE, TABLE
)

unless status.success?
  puts "ERROR: mdb-export 失敗: #{stderr}"
  exit 1
end

imported = 0

i        = 0
access_rows = [] # Access の行の鍵（取り込みのあと、k6 で二重に入れた行を探すのに使う）
dry_run     = ENV["DRY_RUN"].present?
max_delete  = Integer(ENV.fetch("MAX_DELETE", ImportPrune::DEFAULT_MAX_DELETE))

CSV.parse(csv_data, headers: true) do |row|
  i += 1
  attrs = {}

  row.each do |col, value|
    en_col = COLUMN_MAP[col]
    next if en_col.nil?
    attrs[en_col] = fix_mojibake(value.presence)
  end

  DATETIME_COLS.each { |col| attrs[col] = parse_datetime(attrs[col]) }
  DATE_COLS.each     { |col| attrs[col] = parse_datetime(attrs[col])&.to_date }

  attrs["updated_at"] ||= Time.current
  attrs["created_at"] = attrs["updated_at"]

  access_rows << { id: attrs["id"], mno: attrs["mno"], partno: attrs["partno"], sno: attrs["sno"], kzaiko: attrs["kzaiko"] }
  Orderpart.upsert(attrs) unless dry_run
  imported += 1
end

puts dry_run ? "DRY_RUN: Access 部品明細 #{imported}件（何も変えていません）" : "完了: #{imported}件インポート"

# Access に無い行を消す。そのあと、k6 で二重に入れた行を消す（Access の行を残す）。残っている重複は表示する
begin
  ImportPrune.call(Orderpart, access_rows.map { |r| r[:id].to_i }, label: "orderparts", max_delete: max_delete, dry_run: dry_run,
                   soft: true, describe: ImportPrune::ORDERPART_LINE)
  DuplicateOrderparts.supersede(access_rows, max_delete: max_delete, dry_run: dry_run)
rescue ImportPrune::TooMany, DuplicateOrderparts::TooMany => e
  puts "ERROR: #{e.message}"
  exit 1
end
DuplicateOrderparts.call
