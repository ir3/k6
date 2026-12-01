# frozen_string_literal: true

module XlsxReports
  # 受注メモ(jutyu.xls / asp/jutyu111.asp相当)。
  # Order 1件+その明細(Orderpart)からxlsxを生成する。
  # 旧ASPは客先側にクライアントExcelを直接COM操作して手書き伝票のように仕上げる方式だったが、
  # ここではSeikyuReportと同じくサーバー側でTabularReportの型に沿って組み立てる。
  # ページ制御(1ページ目18件/2ページ目以降18件ずつ)は旧asp/jutyu111.asp準拠。
  class JuchuMemoReport < TabularReport
    FIRST_PAGE_ITEMS = 18
    # 客先(C3:G3、20pt)に収まる文字数の目安(全角換算)。C〜Gの列幅の合計(約487px)÷全角1文字(約26.7px)から少し余裕を取った値
    CUSTOMER_MAX_WIDTH = 17.0
    CONTINUATION_PAGE_ITEMS = 18

    def initialize(order)
      @order = order
      @adlist = Adlist.find_by(no: order.adlist_id.to_s)
      # 部品番号あり(Orderpart)・無(NOrderpart)を「順(SNo)」で一本化した明細一覧。
      # orders#sorted画面と共有するOrderSortedItems参照。
      @items = OrderSortedItems.printable(order) # 数量0の明細は印刷せず、上に詰める
      # 注文注釈(旧Access「注文注釈」)。旧ASPは同一MNoの最後の1件を1ページ目の合計行の下に出す
      @annotation = OrderAnnotation.where(mno: order.mno).order(:id).last&.comment.presence
    end

    def filename
      "juchu_memo_#{@order.mno}.xlsx"
    end

    # 受注メモは「白黒印刷」を指定しない。白黒印刷にすると、見出し(A9:I10)の薄い灰色の背景が印刷されないため
    # (白黒のプリンターでは、灰色の背景は網掛けとして印刷される)。

    private

    # 列幅の定義にのみ使う(明細行はcolumnsを介さず2行1組で個別に組み立てるため)。
    # 先頭のmarginは左端の余白用の空列(A列)。明細2行分の高さ(16pt×2=32pt)より
    # 幅を広くしたいので6にしている(3のままでは2行の高さより狭かった)。
    def columns
      [
        # A列は、1ページに収めたときに高さで縮む倍率(18件分のページ)の範囲で、幅いっぱいまで広げた値
        Column.new(key: :margin, width: 15),
        Column.new(key: :code, width: 16),
        Column.new(key: :name, width: 34),
        Column.new(key: :qty, width: 7),
        Column.new(key: :unit, width: 7),
        Column.new(key: :blank, width: 7), # 明細2行分の高さ(20pt×2=40pt)相当の幅にしている
        Column.new(key: :price, width: 11),
        Column.new(key: :oprice, width: 11),
        Column.new(key: :amount, width: 14)
      ]
    end

    def build(workbook)
      items = build_items
      pages = paginate_items(items, FIRST_PAGE_ITEMS, CONTINUATION_PAGE_ITEMS)
      cumulative = 0

      pages.each_with_index do |page_items, idx|
        page_no = idx + 1
        is_last = page_no == pages.size

        workbook.add_worksheet(name: "#{page_no}枚目") do |sheet|
          # どのページも明細の枠を18件分そろえる(空き行にも罫線)ので、ページの高さが同じになる。
          # 幅・高さとも1ページに収め、小計・累計がページの最下行に来るようにする
          sheet.page_setup.fit_to_width = 1
          sheet.page_setup.fit_to_height = 1
          sheet.page_setup.paper_size = 9 # A4(OOXML ST_PaperSizeの9)
          # 左右の余白は最小(0.2インチ≒5mm。これより小さいと、プリンターによっては端が切れる)
          sheet.page_margins.set(top: 0.4, bottom: 0.3, left: 0.2, right: 0.2, header: 0, footer: 0)

          build_header(sheet, page_no)
          build_two_row_items(sheet, page_items, page_no == 1 ? FIRST_PAGE_ITEMS : CONTINUATION_PAGE_ITEMS)

          page_subtotal = page_items.sum { |item| item[:amount] }
          cumulative += page_subtotal
          summary_first_row = sheet.rows.size + 1
          build_footer(sheet, total_pages: pages.size, page_subtotal: page_subtotal, cumulative: cumulative)
          build_annotation(sheet, summary_first_row) if page_no == 1 && @annotation

          set_column_widths(sheet, *columns.map(&:width))
        end
      end
    end

    def build_header(sheet, page_no)
      title_style = style(sheet, size: 16, bold: true, halign: :center)
      sheet.add_row([ nil, nil, nil, nil, nil, nil, nil, nil, page_no.to_s ],
                     # ページ番号の上の線は、I1だけに引く(H1には引かない)
                     style: [ nil, nil, nil, nil, nil, nil, nil, nil, style(sheet, top: :thin, halign: :right) ])
      set_last_row_height(sheet, 13)
      # A:Bに出力した日付(例: 2026年12月1日)を中央寄せで出す
      output_date = Date.current.strftime("%Y年%-m月%-d日")
      date_style = style(sheet, halign: :center)
      sheet.add_row([ output_date, nil, "受注メモ", nil, nil, nil, nil, "No.", @order.mno ],
                     style: [ date_style, date_style, title_style, title_style, title_style, nil, nil, style(sheet, halign: :right), style(sheet, halign: :right) ])
      sheet.merge_cells("A#{sheet.rows.size}:B#{sheet.rows.size}")
      sheet.merge_cells("C#{sheet.rows.size}:E#{sheet.rows.size}")
      set_last_row_height(sheet, 22)

      box_label = style(sheet, border: :thin, halign: :left, size: 8)
      box_value = style(sheet, border: :thin, halign: :center)
      # 外枠(A列)は右辺を持たず、B列は左辺を持たない組み合わせにすることで、
      # A/B間に線を引かず、箱全体の左端(A列の左辺)だけに縦線が来るようにする。
      edge_label = style(sheet, top: :thin, left: :thin, halign: :left, size: 8)
      i_right_line = style(sheet, right: :thin)
      # ラベル行の下線・値行の上線を引かず、ラベルと値が1つの続いた枠に見えるようにする
      b_no_left_no_bottom = style(sheet, top: :thin, right: :thin)
      value_no_top_no_left = style(sheet, right: :thin, bottom: :thin, halign: :center)

      # 客先No.(A3ラベルのみ、値は非表示)、型式のラベル(A5)/値(A6:B6)、
      # 船籍のラベル(F5)/値(G6)、E/#のラベル(A7)/値(A8:B8)は、それぞれラベル行の
      # 下線・値行の上線を引かず1つの続いた枠に見えるようにする
      # (期限H3:I3・適用H5は自己完結した箱のまま)。期限はラベル(H3)/値(I4)も1行ずらす
      # 客先(会社名)はC3:G3を結合して、末尾に「 殿」を付ける(会社名が無いときは空欄)。
      # 「殿」まで付けるとC3:G3の幅を超えて切れる長さのときは、「殿」を4行目(部署名C4:G4)の末尾に回す
      company = @adlist&.company.presence
      tono_on_section = company && text_width("#{company} 殿") > CUSTOMER_MAX_WIDTH
      customer = company && (tono_on_section ? company : "#{company} 殿")
      sheet.add_row([ "客先No.", nil, customer, nil, nil, nil, nil, "期限", nil ],
                     style: [ style(sheet, top: :thin, left: :thin, halign: :left, valign: :top, size: 8), b_no_left_no_bottom,
                             style(sheet, top: :thin, left: :thin, halign: :left, size: 20),
                             style(sheet, top: :thin), style(sheet, top: :thin), style(sheet, top: :thin),
                             style(sheet, top: :thin, right: :thin),
                             style(sheet, top: :thin, left: :thin, halign: :left, valign: :top, size: 8),
                             style(sheet, top: :thin, right: :thin) ])
      set_last_row_height(sheet, 28)
      row = sheet.rows.size
      sheet.merge_cells("C#{row}:G#{row}")

      # 客先No.の値(B4)は表示不要、船名(旧C4)は6行目(C6)へ移した。C〜Gは部署名を結合・中央寄せで表示
      section = @adlist&.section.presence
      section = (section ? "#{section} 殿" : "殿") if tono_on_section
      # 部署名が無くて「殿」だけのときは右端に寄せる
      section_halign = tono_on_section && @adlist&.section.blank? ? :right : :center
      sheet.add_row([ nil, nil, section, nil, nil, nil, nil, nil, @order.rdate&.strftime("%Y/%m/%d") ],
                     style: [ style(sheet, left: :thin, bottom: :thin), value_no_top_no_left,
                             style(sheet, bottom: :thin, halign: section_halign), style(sheet, bottom: :thin), style(sheet, bottom: :thin),
                             style(sheet, bottom: :thin), style(sheet, right: :thin, bottom: :thin),
                             style(sheet, left: :thin, bottom: :thin), value_no_top_no_left ])
      set_last_row_height(sheet, 26)
      row = sheet.rows.size
      sheet.merge_cells("C#{row}:G#{row}")

      # 型式(A5左寄せ/A6:B6結合中央寄せ)・船名(C5ラベル/C6:E6結合の値)・船籍(F5/G6、
      # F/G間の線も消去)・適用(H5、下線と右側の縦線を消去)。I5の上には横罫線を追加する。
      sheet.add_row([ "型式", nil, "船名", nil, nil, "船籍", nil, "適用", nil ],
                     style: [ edge_label, b_no_left_no_bottom,
                             style(sheet, top: :thin, left: :thin, halign: :left, size: 8),
                             style(sheet, top: :thin), style(sheet, top: :thin, right: :thin),
                             style(sheet, top: :thin, left: :thin, halign: :left, size: 8),
                             style(sheet, top: :thin, right: :thin),
                             style(sheet, top: :thin, left: :thin, halign: :left, size: 8),
                             style(sheet, top: :thin, right: :thin) ])
      set_last_row_height(sheet, 14)

      # C〜Hの下線は7行目の上線消去と対になるよう、こちらも消す
      no_border = style(sheet)
      # 船籍の値はF6:G6を結合して、船籍の枠(F:G)の中央に出す
      sheet.add_row([ @order.etype, nil, @order.shipname, nil, nil, @order.country, nil, nil, nil ],
                     style: [ style(sheet, left: :thin, bottom: :thin, halign: :center), value_no_top_no_left,
                             style(sheet, left: :thin, halign: :center, size: 18), no_border, style(sheet, right: :thin),
                             style(sheet, left: :thin, halign: :center), style(sheet, right: :thin, halign: :center),
                             style(sheet, left: :thin, halign: :center), i_right_line ])
      set_last_row_height(sheet, 26)
      row = sheet.rows.size
      sheet.merge_cells("A#{row}:B#{row}")
      sheet.merge_cells("C#{row}:E#{row}")
      sheet.merge_cells("F#{row}:G#{row}")

      # E/#はラベル(A7)/値(A8:B8、結合セルの先頭であるA8に値を入れる)を6行目の下に追加。
      # 型式と同じラベル/値パターン。C〜Hは空の仕切り列。
      # D列は罫線なし・G列は左辺なし・H列は右辺なしにするため、隣接セル側の対応する辺も
      # 一緒に消さないと線が残ってしまう(C列の右辺・E列の左辺・F列の右辺を合わせて消去)。
      # 7行目の下線・8行目の上線も、お互いに消さないと境界線が残るため両方消す。
      row7_c = style(sheet, left: :thin)
      row7_e = style(sheet, right: :thin)
      row7_f = style(sheet, left: :thin)
      row8_c = style(sheet, bottom: :thin, left: :thin)
      row8_e = style(sheet, bottom: :thin, right: :thin)
      row8_f = style(sheet, bottom: :thin, left: :thin)
      row7_g = style(sheet, right: :thin)
      row8_g = style(sheet, bottom: :thin, right: :thin)
      row7_h = style(sheet, left: :thin)
      row8_h = style(sheet, bottom: :thin, left: :thin)

      sheet.add_row([ "E/#", nil, nil, nil, nil, nil, nil, nil, nil ],
                     style: [ edge_label, b_no_left_no_bottom, row7_c, no_border, row7_e, row7_f, row7_g, row7_h, i_right_line ])
      set_last_row_height(sheet, 14)

      sheet.add_row([ @order.engno, nil, nil, nil, nil, nil, nil, nil, nil ],
                     style: [ style(sheet, left: :thin, bottom: :thin, halign: :center), value_no_top_no_left,
                             row8_c, style(sheet, bottom: :thin), row8_e, row8_f, row8_g, row8_h, i_right_line ])
      set_last_row_height(sheet, 14)
      row = sheet.rows.size
      sheet.merge_cells("A#{row}:B#{row}")
    end

    # 1明細=2行(1行目:備考、2行目:部品コード/品名/数量/単位/単価/金額)。旧ASPの列構成に合わせている。
    # capacity件分の枠を作る。明細が足りない分は空き行(罫線だけ)にして、小計をページの最下行に寄せる
    def build_two_row_items(sheet, items, capacity)
      header_style = style(sheet, border: :thin, bold: true, halign: :center, valign: :center, fill: "FFC0C0C0")
      # C〜F列(品名・数量・単位・空き)は、見出し2行の間に線を引かない(9行目の下辺・10行目の上辺を消す)
      header_no_bottom = style(sheet, top: :thin, left: :thin, right: :thin, bold: true, halign: :center, valign: :center, fill: "FFC0C0C0")
      header_no_top = style(sheet, bottom: :thin, left: :thin, right: :thin, bold: true, halign: :center, valign: :center, fill: "FFC0C0C0")
      sheet.add_row([ nil, "品名コード", "品名", "数量", "単位", nil, "単価", nil, "金額" ],
                     style: Array.new(9) { |col| (2..5).cover?(col) ? header_no_bottom : header_style })
      sheet.merge_cells("G#{sheet.rows.size}:H#{sheet.rows.size}")
      set_last_row_height(sheet, 14)
      sheet.add_row([ nil, "部品コード", nil, nil, nil, nil, "定価", "海外他", nil ],
                     style: Array.new(9) { |col| (2..5).cover?(col) ? header_no_top : header_style })
      set_last_row_height(sheet, 14)

      (items + Array.new([ capacity - items.size, 0 ].max)).each do |item|
        item ||= {}
        row1_default = style(sheet, top: :thin, left: :thin, right: :thin)
        row2_default = style(sheet, bottom: :thin, left: :thin, right: :thin)
        # B列(部品コード)だけ、2行の間(備考行の下辺)に破線を入れる(旧jutyu.xlsテンプレートの見た目に合わせる)
        # B列(上段=品名コード、下段=部品コード)は中央寄せ
        b_row1 = style(sheet, top: :thin, left: :thin, right: :thin, bottom: :dashed, halign: :center)
        b_row2 = style(sheet, top: :dashed, bottom: :thin, left: :thin, right: :thin, halign: :center)

        # H列は本来「海外他」単価用の枠だが、国内向けでも掛け率が付くことがあり、
        # その場合はこの枠に掛け率が入るため、2行のうち上段(備考行)に掛け率を表示する。
        # 0・1(掛け率なし/等倍)は通常値なので表示せず、それ以外の時だけ出す。
        rate_display = item[:rate] unless item[:rate].nil? || [ 0, 1 ].include?(item[:rate].to_f)
        sheet.add_row(
          [ nil, nil, item[:info], nil, nil, nil, nil, rate_display, nil ],
          style: [ row1_default, b_row1, row1_default, row1_default, row1_default, row1_default, row1_default,
                  style(sheet, top: :thin, left: :thin, right: :thin, halign: :right), row1_default ]
        )
        set_last_row_height(sheet, 20)
        sheet.add_row(
          [ nil, item[:code], item[:name], item[:qty], item[:unit], nil, item[:price], item[:oprice], item[:amount] ],
          style: [
            row2_default,
            b_row2,
            row2_default,
            style(sheet, bottom: :thin, left: :thin, right: :thin, halign: :right),
            style(sheet, bottom: :thin, left: :thin, right: :thin, halign: :center),
            row2_default,
            style(sheet, bottom: :thin, left: :thin, right: :thin, halign: :right, number_format: "#,##0"),
            style(sheet, bottom: :thin, left: :thin, right: :thin, halign: :right, number_format: "#,##0"),
            style(sheet, bottom: :thin, left: :thin, right: :thin, halign: :right, number_format: "#,##0")
          ]
        )
        set_last_row_height(sheet, 20)
      end
    end

    # 単価・金額は旧ASPの見積テーブルと同じ求め方(ItemPricing: 掛け率を掛けて切り上げまるめ。バラ売りはバラ単価)。
    # 定価(単価の列)と、掛け率を掛けて切り上げた単価(もう1つの列)が違うときだけ、後者を出す。
    def build_items
      @items.map do |item|
        pricing = ItemPricing.for(item)
        list_price = pricing.bulk ? pricing.price : item.unitpd.to_i

        {
          code: item.code,
          info: item.info,
          name: item.name,
          qty: pricing.qty,
          unit: (item.unit unless pricing.bulk),
          price: list_price,
          oprice: (pricing.price if pricing.price != list_price),
          rate: item.rate,
          amount: pricing.amount
        }
      end
    end

    # 文字列の幅(全角1、半角(英数字・記号・半角カナ)0.5で数える)
    def text_width(text)
      text.to_s.each_char.sum { |c| c.ord < 0x80 || (0xFF61..0xFF9F).cover?(c.ord) ? 0.5 : 1.0 }
    end

    # 小計・累計は1行ずつ(H列にラベル、I列に値、それぞれ四辺を罫線で囲む)
    def add_summary_row(sheet, label, value)
      label_style = style(sheet, border: :thin, halign: :right, bold: true)
      value_style = style(sheet, border: :thin, halign: :right, bold: true, number_format: "#,##0")
      sheet.add_row([ nil, nil, nil, nil, nil, nil, nil, label, value ],
                     style: [ nil, nil, nil, nil, nil, nil, nil, label_style, value_style ])
      set_last_row_height(sheet, 20)
    end

    def build_footer(sheet, total_pages:, page_subtotal:, cumulative:)
      add_summary_row(sheet, "小計", page_subtotal)
      add_summary_row(sheet, "累計", cumulative) if total_pages > 1
    end

    # 注文注釈は1ページ目の集計(小計・累計)と同じ行の左側(A〜G列)に、集計の行をまとめて結合して出す
    # (旧ASPは小計の下のB47に出していた。集計を最下行のままにするため、集計の行の空いている所に置く)
    # 小計だけ(1行)のときも、累計があるときと同じく2行分の欄にするため、空の行を1行足す(H・I列は空欄)
    def build_annotation(sheet, first_row)
      if sheet.rows.size == first_row
        sheet.add_row(Array.new(9))
        set_last_row_height(sheet, 20)
      end
      last_row = sheet.rows.size
      cell = sheet.rows[first_row - 1].cells[0]
      cell.value = @annotation
      cell.style = style(sheet, halign: :left, valign: :center, wrap: true)
      sheet.merge_cells("A#{first_row}:G#{last_row}")
    end
  end
end
