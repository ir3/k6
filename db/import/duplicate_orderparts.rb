# frozen_string_literal: true

# 部品明細（orderparts）の重複を防ぐ・見つける。
#
# 同じ取引（MNo）に、同じ部品・同じ「順」の明細が2行以上あると、注文部品詳細で同じ部品が2行並んで見える。
# 典型は、同じ取引の明細を k6 でも旧システム（Access）でも入れてから、Access を取り込んだ場合
# （2026-12-02 に 取引 202612001 で、k6 で入れた6行と Access の6行が重複した）。
# 取り込み（upsert）は ID で行を上書きするので、同じ内容でも ID が違う行は、別の行として並んで残る。
#
# 1. supersede（取り込みの後始末）: Access に同じ取引・部品・順の行があるのに、Access に無い ID で k6 にある行を、
#    k6 で二重に入れた行（または、前回の取り込みのあと Access 側で消された行）として論理削除する。取り込み期間中は Access が正（Access の行を残す）。
#    - 消すのは、Access の行と、取引・部品・順（と、在庫行の印「^」）が同じで、ID が Access に無い、k6 の行だけ。
#      Access の中で重複している行（どちらも Access の ID）は、旧システムのデータなので触らない
#    - 部品番号が空の行は対象外
#    - 消す行数が max_delete（既定 50）を超えたら、何も消さずに止まる（別の Access ファイルの取り違えなどの対策）。
#      承知の上なら、MAX_DELETE=件数
#    - dry_run のときは、何も変えず、消す行を表示するだけ
#    - 消した行は、実行のたびに全部表示する（数量が違うこともあるので、あとから確認できるように）。物理削除はしない
# 2. call（確認用）: それでも残っている重複（Access の中の重複など）を、表示だけする
module DuplicateOrderparts
  DEFAULT_MAX_DELETE = 50
  LIST_LIMIT = 30

  # 消す行が多すぎるときに出す。何も消していない
  class TooMany < StandardError; end

  module_function

  # 取引・部品・順（と在庫行の印）が同じ行かを比べる鍵。部品番号は、前後の空白と大文字小文字を無視する
  def key(mno, partno, sno, kzaiko)
    [ mno.to_i, partno.to_s.strip.upcase, sno&.to_i, kzaiko.presence ]
  end

  # Access にある行の鍵を持つ、Access に無い ID の k6 の行（＝k6 で二重に入れた行）
  # access_rows: Access の行の [{ id:, mno:, partno:, sno:, kzaiko: }, ...]
  def k6_copies(access_rows)
    rows = access_rows.reject { |r| r[:partno].to_s.strip.empty? }
    return [] if rows.empty?

    ids = rows.to_set { |r| r[:id].to_i }
    keys = rows.to_set { |r| key(r[:mno], r[:partno], r[:sno], r[:kzaiko]) }
    mnos = rows.map { |r| r[:mno].to_i }.uniq
    mnos.each_slice(500).flat_map do |slice|
      Orderpart.unscoped.where(deleted_at: nil, mno: slice).where.not(partno: [ nil, "" ]).order(:id).to_a
    end.select { |o| !ids.include?(o.id) && keys.include?(key(o.mno, o.partno, o.sno, o.kzaiko)) }
  end

  # k6 で二重に入れた行を論理削除する。消した（dry_run のときは消すはずの）行を返す
  def supersede(access_rows, max_delete: DEFAULT_MAX_DELETE, dry_run: false, io: $stdout)
    copies = k6_copies(access_rows)
    if copies.empty?
      io.puts "orderparts: Access に無い ID で重複している明細はありません（削除 0 件）"
      return []
    end

    copies.each do |o|
      io.puts "  対象 id=#{o.id} 取引=#{o.mno} 部品=#{o.partno} 順=#{o.sno} 数量=#{o.qty}（Access の行を残します）"
    end
    if copies.size > max_delete
      raise TooMany, "orderparts: Access に無い ID で重複している明細が #{copies.size} 件あり、上限 #{max_delete} 件を超えるので、何も削除しません。" \
                     "取り違えでなければ、MAX_DELETE=#{copies.size} を付けて実行し直してください"
    end

    if dry_run
      io.puts "orderparts: DRY_RUN のため、#{copies.size} 件は削除しません"
    else
      now = Time.current
      copies.each_slice(500) { |slice| Orderpart.unscoped.where(id: slice.map(&:id)).update_all(deleted_at: now) }
      io.puts "orderparts: Access に無い ID で重複していた明細を #{copies.size} 件、論理削除しました（Access の行を残しました）"
    end
    copies
  end

  # 重複している取引・部品・順を返す。[{ mno:, partno:, sno:, ids: [...] }, ...]（MNo の新しい順）
  def groups
    Orderpart.unscoped.where(deleted_at: nil).where.not(partno: [ nil, "" ])
             .group(:mno, :partno, :sno).having("COUNT(*) > 1")
             .pluck(:mno, :partno, :sno, Arel.sql("GROUP_CONCAT(id)"))
             .map { |mno, partno, sno, ids| { mno: mno, partno: partno, sno: sno, ids: ids.split(",").map(&:to_i).sort } }
             .sort_by { |g| [ -g[:mno].to_i, g[:sno].to_i ] }
  end

  # 残っている重複を表示する（消さない）
  def call(io: $stdout, limit: LIST_LIMIT)
    found = groups
    if found.empty?
      io.puts "部品明細の重複はありません。"
      return found
    end

    io.puts "注意: 同じ取引・部品・順の明細が2行以上ある組が #{found.size} 件（#{found.map { |g| g[:mno] }.uniq.size} 取引）あります。"
    io.puts "      注文部品詳細で同じ部品が重複して見えます。どちらを残すか確認してください（消してはいません）。"
    found.first(limit).each do |g|
      io.puts "  取引=#{g[:mno]} 部品=#{g[:partno]} 順=#{g[:sno]} id=#{g[:ids].join(',')}"
    end
    io.puts "  … ほか #{found.size - limit} 件" if found.size > limit
    found
  end
end
