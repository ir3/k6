# frozen_string_literal: true

module XlsxReports
  # 部品荷札(excel/明陽丸-ドックエフ.xlsのSheet1を参考にした荷札)。
  # 部品1点につき、枠で囲んだ2行の札を1枚出し、A4縦に5枚ずつ(10行ごとに改ページ)並べる。
  # - 上段: A=ItemNo(「1」「0」は出さない)、B=備考、C=販売単位が数字のとき「 (10S)」の形
  # - 下段: A=部品コード、B=品名、C=数量
  # 最後に、船名を大きく書いた札を1枚付ける。数量0の明細と、部品番号の無い明細(NOrderpart)は出さない。
  # 参考原本の印刷設定(A4縦・余白0・倍率150%)に合わせる。
  class NifudaReport < BaseReport
    FONT_NAME = "MS PGothic"
    FONT_SIZE = 15
    ROW_HEIGHT = 50.1 # 1行の高さ(pt)。札1枚は2行
    TAGS_PER_PAGE = 5 # 倍率150%のA4縦に収まる札の数
    COLUMN_WIDTHS = [ 14.9, 45.6, 7.2 ].freeze # 部品コード / 品名 / 数量
    # 船名の札の文字の大きさ(pt)。品名の列(B)に収まる幅から、船名が長いときは小さくする
    SHIP_NAME_MAX_SIZE = 72
    SHIP_NAME_COLUMN_PT = 230
    # ItemNoの初期値(「1」「0」)は意味を持たないので出さない(見積書と同じ)
    DEFAULT_ITEMNOS = %w[1 0].freeze

    def initialize(order)
      @order = order
      @items = OrderSortedItems.printable(order).select { |item| item.source == :orderpart }
    end

    def filename
      "nifuda_#{@order.mno}.xlsx"
    end

    private

    def build(workbook)
      workbook.add_worksheet(name: "部品荷札") do |sheet|
        setup_page(sheet)
        tag_count = @items.size + 1 # 最後に船名の札
        grid = Grid.new(tag_count * 2, COLUMN_WIDTHS.size, font_name: FONT_NAME)
        @items.each_with_index { |item, idx| write_tag(grid, idx * 2 + 1, item) }
        write_ship_name_tag(grid, @items.size * 2 + 1)
        (1..tag_count * 2).each { |row| grid.height(row, ROW_HEIGHT) }
        grid.emit(sheet, self)
        set_column_widths(sheet, *COLUMN_WIDTHS)
        add_page_breaks(sheet, tag_count)
      end
    end

    # 参考原本と同じ: A4縦、余白0、倍率150%
    def setup_page(sheet)
      sheet.page_setup.paper_size = 9
      sheet.page_setup.orientation = :portrait
      sheet.page_setup.scale = 150
      sheet.page_margins.set(top: 0, bottom: 0, left: 0, right: 0, header: 0, footer: 0)
    end

    # 札5枚(10行)ごとに改ページする(札が2ページにまたがらないように)
    def add_page_breaks(sheet, tag_count)
      (TAGS_PER_PAGE...tag_count).step(TAGS_PER_PAGE) { |tag| sheet.add_page_break("A#{tag * 2 + 1}") }
    end

    # 1枚の札。top=上段の行、top+1=下段の行
    def write_tag(grid, top, item)
      itemno = item.itemno.to_s.strip
      itemno = nil if DEFAULT_ITEMNOS.include?(itemno)
      attrs = { size: FONT_SIZE, bold: true, valign: :center }
      grid.text(top, 1, 1, itemno, type: :string, halign: :left, **attrs)
      grid.text(top, 2, 2, (" #{item.info}" if item.info.present?), halign: :left, **attrs)
      grid.text(top, 3, 3, unit_label(item), halign: :center, **attrs)
      grid.text(top + 1, 1, 1, item.code, type: :string, halign: :left, **attrs)
      grid.text(top + 1, 2, 2, item.name, halign: :left, **attrs)
      grid.text(top + 1, 3, 3, ItemPricing.for(item).qty, halign: :center, **attrs)
      box_tag(grid, top)
    end

    # 販売単位が数字のとき、数量の上に「 (10S)」と出す(文字の単位は出さない)
    def unit_label(item)
      sel = item.unit.to_s.strip
      " (#{sel}S)" if SalesUnit.numeric?(sel)
    end

    # 札の外枠(上段の上辺・下段の下辺と、左右の縦線)。2行の間には線を引かない
    def box_tag(grid, top)
      (1..COLUMN_WIDTHS.size).each do |col|
        grid.line(top, col, col, :top)
        grid.line(top + 1, col, col, :bottom)
        [ top, top + 1 ].each do |row|
          grid.line(row, col, col, :left)
          grid.line(row, col, col, :right)
        end
      end
    end

    # 最後の船名の札。品名の列(B)を2行結合して、船名を大きく中央に書く
    def write_ship_name_tag(grid, top)
      grid.text(top, 2, 2, @order.shipname, rows: 2, size: ship_name_size, bold: true, halign: :center, valign: :center)
      box_tag(grid, top)
    end

    # 船名の文字の大きさ。全角1文字は文字サイズと同じ幅、半角は半分として、Bの列に収まる大きさにする
    def ship_name_size
      width = @order.shipname.to_s.each_char.sum { |c| c.ord < 0x80 || (0xFF61..0xFF9F).cover?(c.ord) ? 0.5 : 1.0 }
      return SHIP_NAME_MAX_SIZE if width.zero?

      [ SHIP_NAME_MAX_SIZE, (SHIP_NAME_COLUMN_PT / width).floor ].min
    end
  end
end
