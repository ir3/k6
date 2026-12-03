# frozen_string_literal: true

# Access から取り込む在庫台帳（stocks / stockbs）と部品明細（orderparts）で、Access に無くなった行を、k6 側からも取り除く。
#
# 取り込み（upsert）は、ID で行を追加・更新するだけで、削除は伝わらない。
# 本番の旧システムでは、台帳の行を消すことがある（旧 hzaikodel.asp が ZID を指定して行を削除する）。
# そのまま取り込み直すと、消えたはずの行が k6 に残り、在庫数が食い違う（2026-11-11 に A部品で10行、B部品で2行あった）。
# 本番へは Mac の DB を丸ごとコピーするので、取り込みのあと、Access と同じ行にそろえる必要がある。
#
# 安全のための決まり:
# - 消すのは「Access の最大ID以下で、Access に無い行」だけ。k6 で後から足した行（IDが Access の最大より大きい行）は消さない
# - 消す行数が max_delete（既定 50）を超えたら、何も消さずに止まる（Access の読み込みの失敗や、別のファイルを
#   取り違えたときに、大量に消さないため）。承知の上なら、MAX_DELETE=件数 を付けて実行する
# - Access から行が1行も読めなかったときは、何も消さない
# - DRY_RUN=1 を付けると、何も変えずに、消す行（と追加される行数）を表示するだけにする
# - 消した行は、実行のたびに全部表示する（あとから、どの行が消えたか分かるように）
#
# 部品明細（orderparts）は、k6 で削除すると deleted_at に日時を入れる（論理削除）ので、ここでも物理削除はせず、
# 有効な行だけを論理削除する（soft: true）。2026-12-03 に、取引 202610021 で Access から消えた古い8行が k6 に残り、
# 「順」が本番と違って見えた（Access の最大ID以下で Access に無い行が、k6 に58行〔24取引〕あった）。
module ImportPrune
  DEFAULT_MAX_DELETE = 50
  LIST_LIMIT = 50

  # 消す行が多すぎるときに出す。何も消していない
  class TooMany < StandardError; end

  module_function

  # Access に無い行の ID（Access の最大ID以下のものだけ）
  # model: ActiveRecord のモデル、access_ids: Access にある行の ID
  # active_only: true なら、論理削除（deleted_at）されていない行だけを調べる
  def stale_ids(model, access_ids, active_only: false)
    access = access_ids.to_set
    return [] if access.empty?

    limit = access.max
    rows = active_only ? model.unscoped.where(deleted_at: nil) : model.unscoped
    rows.pluck(:id).select { |id| id <= limit && !access.include?(id) }.sort
  end

  # 在庫台帳の、表示用の1行
  STOCK_LINE = ->(row) { "id=#{row.id} 部品=#{row.partno} 数量=#{row.num} 取引=#{row.mno} 日付=#{row.indate} 備考=#{row.memo.to_s.strip}" }
  # 部品明細の、表示用の1行
  ORDERPART_LINE = ->(row) { "id=#{row.id} 取引=#{row.mno} 順=#{row.sno} 部品=#{row.partno} 数量=#{row.qty}" }

  # Access に無い行を削除する。消した（DRY_RUN のときは消すはずの）行の ID を返す
  # 戻り値: { ids: [...], deleted: 件数 }
  # soft: true なら、物理削除せず、有効な行の deleted_at に日時を入れる（部品明細）。describe: 表示する1行の作り方
  def call(model, access_ids, label:, max_delete: DEFAULT_MAX_DELETE, dry_run: false, io: $stdout, soft: false, describe: STOCK_LINE)
    if access_ids.to_a.empty?
      io.puts "#{label}: Access から行が1行も読めなかったので、何も削除しません"
      return { ids: [], deleted: 0 }
    end

    ids = stale_ids(model, access_ids, active_only: soft)
    if ids.empty?
      io.puts "#{label}: Access に無い行はありません（削除 0 件）"
      return { ids: [], deleted: 0 }
    end

    if ids.size > max_delete
      show(model, ids, io, describe)
      raise TooMany, "#{label}: Access に無い行が #{ids.size} 件あり、上限 #{max_delete} 件を超えるので、何も削除しません。" \
                     "取り違えでなければ、MAX_DELETE=#{ids.size} を付けて実行し直してください"
    end

    show(model, ids, io, describe)
    if dry_run
      io.puts "#{label}: DRY_RUN のため、#{ids.size} 件は削除しません"
      return { ids: ids, deleted: 0 }
    end

    now = Time.current
    deleted = ids.each_slice(500).sum do |slice|
      soft ? model.unscoped.where(id: slice).update_all(deleted_at: now) : model.unscoped.where(id: slice).delete_all
    end
    io.puts "#{label}: Access に無い行を #{deleted} 件#{soft ? '論理削除' : '削除'}しました"
    { ids: ids, deleted: deleted }
  end

  # 消す行（消した行）を表示する
  def show(model, ids, io, describe)
    rows = model.unscoped.where(id: ids.first(LIST_LIMIT)).order(:id)
    rows.each { |row| io.puts "  対象 #{describe.call(row)}" }
    io.puts "  …ほか #{ids.size - LIST_LIMIT} 件" if ids.size > LIST_LIMIT
  end
end
