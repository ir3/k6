# frozen_string_literal: true

# 部品使用取引船一覧（旧 partsuselist.asp）。ある部品を使った取引（注文）を、取引管理No.の新しい順に並べる。
#
# 旧ASPは Access の保存済みクエリ v部品船 を、部品番号が一致する行（PartNo='…'）だけ引いていた。その定義（MSysQueries）は次のとおり。
#   部品明細 INNER JOIN 注文台帳（MNo）INNER JOIN 新潟部品（PartNo = 部品コード）
#   から PartNo・PartID・MNo・ShipName・和文名称 を出す
# k6 では、部品明細は orderparts、注文台帳は orders、新潟部品は parts（Ａ部品台帳）。
#
# 旧ASPとの違い:
# - 旧クエリは新潟部品（Ａ部品）に無い部品を出さなかった。k6 では注文部品詳細と同じく、部品台帳（Ａ部品）に無ければ
#   KE部品台帳（Ｂ部品）も探す（Orderpart#master_part と同じ）
# - 同じ注文に同じ部品が何行あっても、その注文は1行にする（旧ASPは明細の行ごとに同じ注文が並んだ）。
#   同じ取引管理No.の注文が複数あるときは（実データに多い）、旧ASPの結合と同じく、注文ごとに1行（船名が違うことがある）
# - 部品コードは大文字小文字を区別しない（実データに小文字まじりの部品コードがある）
#
# 削除済みの明細・取引は、Orderpart と Order の default_scope で除かれる。
class PartUseOrders
  # company: 取引先（会社名と部課名。取引先台帳に無ければ nil）
  Row = Data.define(:order, :mno, :shipname, :company, :engno, :etype, :updated_at)

  attr_reader :code

  def initialize(code)
    @code = code.to_s.strip
  end

  # 入力が空か
  def blank? = code.empty?

  # 部品台帳（Ａ部品）の該当部品。無ければ KE部品台帳（Ｂ部品）。どちらにも無ければ nil
  def part
    return nil if blank?

    @part ||= Part.where("UPPER(pcode) = ?", code.upcase).first || Kepart.where("UPPER(pcode) = ?", code.upcase).first
  end

  # 取引管理No.の新しい順（旧ASPの ORDER BY MNo DESC）
  def rows
    return [] if blank?

    @rows ||= begin
      mnos = Orderpart.unscope(:order).where("UPPER(partno) = ?", code.upcase).distinct.pluck(:mno).compact
      # 注文の側から引くので、同じ注文に同じ部品が何行あっても、その注文は1行になる
      orders = Order.unscope(:order).where(mno: mnos).order(mno: :desc, id: :desc).to_a
      companies = company_names(orders)
      orders.map do |order|
        Row.new(order: order, mno: order.mno, shipname: order.shipname, company: companies[order.adlist_id.to_s],
                engno: order.engno, etype: order.etype, updated_at: order.updated_at)
      end
    end
  end

  # 部品も取引も見つからないか（部品コードの打ち間違いなど）
  def unknown?
    !blank? && part.nil? && rows.empty?
  end

  private

  # 注文の取引先No.（adlist_id）から、取引先の表示名（会社名 部課名）を引く。1回の問い合わせでまとめて引く。
  # 取引台帳の一覧と同じく、取引先台帳の「取引先No.」（no 列。文字）で探す
  def company_names(orders)
    Adlist.where(no: orders.map { |order| order.adlist_id.to_s }.uniq).to_h do |adlist|
      [ adlist.no, [ adlist.company, adlist.section ].compact_blank.join(" ").presence ]
    end
  end
end
