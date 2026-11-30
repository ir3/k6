require "test_helper"

# 注文部品詳細編集（orderparts#edit / update / destroy。旧 partsin2.asp）のテスト
class OrderpartsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @order = Order.create!(mno: 202610001, adlist_id: 1, shipname: "第一丸", country: "日本", irate: 0.8)
    # 1個あたりの重量は 2.0kg ÷ 計測単位2 = 1.0kg
    @part = Part.create!(pcode: "A001", jname: "和文の名称", ename: "English name", newprice: 1228,
                         weightkg: 2.0, munit: 2, sel_unit: "個")
    @orderpart = Orderpart.create!(mno: @order.mno, sno: 10, partno: "A001", itemno: "5", info: "元の備考",
                                   qty: 2, unitpd: 1228, irate: 0.8, totala: 2456, unitweight: 1.0, totalweight: 2.0)
  end

  def patch_field(**attrs)
    patch orderpart_url(@orderpart), params: { orderpart: attrs }
  end

  test "the sno on the order screen links to the edit screen" do
    get order_url(@order)
    assert_select "a[href=?]", edit_orderpart_path(@orderpart), text: "10"
  end

  test "a row without a sno still has a link to the edit screen" do
    @orderpart.update!(sno: nil)
    get order_url(@order)
    assert_select "a[href=?]", edit_orderpart_path(@orderpart), text: "-"
  end

  test "edit shows the part, the quantity table and the price calculation" do
    get edit_orderpart_url(@orderpart)
    assert_response :success
    assert_select "title", /Ａ部品詳細編集/
    assert_select "a[href=?]", part_path(@part), text: "A001"
    assert_select "td", text: "和文の名称"
    assert_select "td", text: "元の備考"
    assert_select "td", text: "個"
    assert_select "span", text: /取引No\. 202610001/
    # 数量2 × 単価1,228 = 2,456。掛け率は注文のA部品掛け率0.8 → 単純計算 982、上 990、捨 980
    assert_select "td", text: "1,228", count: 2
    assert_select "td", text: "2,456"
    assert_select "td", text: "0.8"
    assert_select "td", text: "982"
    assert_select "td", text: "990"
    assert_select "td", text: "980"
    assert_select "a[href=?]", order_path(@order), text: "注文部品詳細へ戻る"
  end

  test "the name follows the country of the order" do
    @order.update!(country: "韓国")
    get edit_orderpart_url(@orderpart)
    assert_select "td", text: "English name"
    assert_select "td", text: "和文の名称", count: 0
  end

  test "edit falls back to the other name when one is empty" do
    @part.update!(jname: nil)
    get edit_orderpart_url(@orderpart)
    assert_select "td", text: "English name"
  end

  test "edit works for a part that is only in the kepart master" do
    kepart = Kepart.create!(pcode: "KE001", jname: "KE部品", ename: "KE part")
    row = Orderpart.create!(mno: @order.mno, sno: 20, partno: "KE001", qty: 1, unitpd: 10, irate: 1.0)
    get edit_orderpart_url(row)
    assert_response :success
    assert_select "a[href=?]", kepart_path(kepart), text: "KE001"
  end

  test "edit works for a part that is in no master" do
    row = Orderpart.create!(mno: @order.mno, sno: 20, partno: "NOMASTER", qty: 1, unitpd: 10, irate: 1.0)
    get edit_orderpart_url(row)
    assert_response :success
    assert_select "td", text: "NOMASTER"
    # どの台帳にも無い部品の明細は、Ａ部品でもＢ部品でもないので、これまでどおりの名前
    assert_select "title", /注文部品詳細編集/
    assert_select "title", text: /Ａ部品詳細編集/, count: 0
  end

  test "edit has one form per item and a quantity grid from 0 to 99" do
    get edit_orderpart_url(@orderpart)
    %w[sno itemno info qty].each do |field|
      assert_select "form[action=?][method='post'] input[name='orderpart[#{field}]']", orderpart_path(@orderpart)
    end
    assert_select "form input[name=_method][value=patch]"
    assert_select "button[name='orderpart[qty]']", count: 100
    assert_select "button[name='orderpart[qty]'][value='0']"
    assert_select "button[name='orderpart[qty]'][value='99']"
    # 今の数量(2)の升目だけ強調する
    assert_select "button[name='orderpart[qty]'].bg-warning", count: 1
    assert_select "button[name='orderpart[qty]'][value='2'].bg-warning"
  end

  test "the loose quantity form is shown only for a part sold by a number of pieces" do
    get edit_orderpart_url(@orderpart)
    assert_select "input[name='orderpart[bqty]']", false

    @part.update!(sel_unit: "10")
    @orderpart.update!(bqty: 49)
    get edit_orderpart_url(@orderpart)
    assert_select "input[name='orderpart[bqty]'][value='49']"
    # バラ売単価 1,228 ÷ 10 = 123、バラ売数 49、バラ売数*単価 = 122.8*49 = 6,017
    assert_select "td", text: "123"
    assert_select "td", text: "49"
    assert_select "td", text: "6,017"
  end

  test "a stock row (^) is marked on the edit screen" do
    @orderpart.update!(kzaiko: "^")
    get edit_orderpart_url(@orderpart)
    assert_select "tr[style*='#00ffff']", minimum: 1
  end

  test "update changes the sno and goes back to the order screen with a message" do
    patch_field(sno: "25")
    assert_redirected_to order_url(@order, row: "orderpart_#{@orderpart.id}")
    assert_equal 303, response.status
    assert_equal "部品 A001 の順を登録しました。", flash[:notice]
    assert_equal 25, @orderpart.reload.sno
    follow_redirect!
    assert_select ".alert-success", /部品 A001 の順を登録しました。/
  end

  test "the rows of the order screen have ids to scroll to after the update" do
    get order_url(@order, row: "orderpart_#{@orderpart.id}")
    assert_select "tr#orderpart_#{@orderpart.id}"
    assert_select "table[data-controller=scroll-to-row][data-scroll-to-row-id-value=?]", "orderpart_#{@orderpart.id}"
  end

  test "delete goes back to the top of the order screen because the row is gone" do
    delete orderpart_url(@orderpart)
    assert_redirected_to order_url(@order)
  end

  test "update goes back to the order list when the order is not found" do
    @order.destroy!
    patch_field(sno: "25")
    assert_redirected_to orders_url
    assert_equal 25, @orderpart.reload.sno
  end

  test "update changes the item no, the remark and the loose quantity" do
    patch_field(itemno: "9")
    patch_field(info: "新しい備考")
    patch_field(bqty: "12")
    @orderpart.reload
    assert_equal [ "9", "新しい備考", 12 ], [ @orderpart.itemno, @orderpart.info, @orderpart.bqty ]
  end

  test "update of the quantity recalculates the total amount and the total weight" do
    patch_field(qty: "7")
    @orderpart.reload
    assert_equal [ 7, 8596, 7.0 ], [ @orderpart.qty, @orderpart.totala, @orderpart.totalweight ]
    assert_equal "部品 A001 の数量を登録しました。", flash[:notice]
  end

  test "update from the quantity grid" do
    patch orderpart_url(@orderpart), params: { orderpart: { qty: "0" } }
    assert_equal [ 0, 0, 0.0 ], @orderpart.reload.then { [ it.qty, it.totala, it.totalweight ] }
  end

  test "update refuses an invalid value with a message and keeps the edit screen" do
    patch_field(sno: "abc")
    assert_response :unprocessable_entity
    assert_select ".alert-error, .alert-danger, .alert", /順は -99999 から 99999 の整数で入力してください。/
    assert_select "title", /Ａ部品詳細編集/
    assert_equal 10, @orderpart.reload.sno
  end

  test "update refuses a negative quantity" do
    patch_field(qty: "-1")
    assert_response :unprocessable_entity
    assert_equal 2, @orderpart.reload.qty
  end

  test "update without any item is refused without an error page" do
    patch orderpart_url(@orderpart)
    assert_response :unprocessable_entity
    assert_select ".alert", /登録する項目がありません/
  end

  test "update ignores items that are not on the edit screen" do
    patch_field(unitpd: "1", partno: "HACK", mno: "999999999", info: "備考だけ")
    @orderpart.reload
    assert_equal [ 1228, "A001", 202610001, "備考だけ" ], [ @orderpart.unitpd, @orderpart.partno, @orderpart.mno, @orderpart.info ]
  end

  test "destroy deletes the part row physically and goes back to the order" do
    other = Orderpart.create!(mno: @order.mno, sno: 20, partno: "B002", qty: 1, unitpd: 10, irate: 1.0)
    delete orderpart_url(@orderpart)
    assert_redirected_to order_url(@order)
    assert_equal 303, response.status
    assert_equal "部品 A001 を削除しました。", flash[:notice]
    assert_equal 0, Orderpart.unscoped.where(id: @orderpart.id).count
    assert_equal 1, Orderpart.unscoped.where(id: other.id).count
  end

  test "the order screen no longer lists a deleted part row" do
    delete orderpart_url(@orderpart)
    get order_url(@order)
    assert_select "a[href=?]", edit_orderpart_path(@orderpart), false
  end

  test "the edit screen has a delete button that confirms with Turbo and uses DELETE" do
    get edit_orderpart_url(@orderpart)
    assert_select "form[action=?][data-turbo-confirm]", orderpart_path(@orderpart) do
      assert_select "input[name=_method][value=delete]"
      assert_select "button", text: "この部品を削除する"
    end
  end

  test "a deleted row cannot be edited" do
    delete orderpart_url(@orderpart)
    get edit_orderpart_url(@orderpart)
    assert_response :not_found
  end

  test "edit, update and destroy need a login" do
    delete session_url
    get edit_orderpart_url(@orderpart)
    assert_redirected_to new_session_url(format: :html)
    patch_field(sno: "99")
    assert_redirected_to new_session_url(format: :html)
    delete orderpart_url(@orderpart)
    assert_redirected_to new_session_url(format: :html)
    @orderpart.reload
    assert_equal 10, @orderpart.sno
  end
  # 注文部品詳細の一覧は、各グループの中を「順」順(同じ順は作成順)に並べる
  def listed_orderpart_ids
    # 部品コードと「順」の2つのリンクが、同じ編集画面を指すので、重複を除く
    css_select("a").map { |a| a["href"].to_s[%r{\A/orderparts/(\d+)/edit\z}, 1]&.to_i }.compact.uniq
  end

  def part_row(partno, sno)
    Part.find_or_create_by!(pcode: partno) { |part| part.jname = partno }
    Orderpart.create!(mno: @order.mno, sno: sno, partno: partno, qty: 1, unitpd: 10, irate: 1.0)
  end

  test "the order screen lists the part rows in sno order and ties in creation order" do
    r2 = part_row("A002", 5)
    r3 = part_row("A003", 20)
    r4 = part_row("A004", 5)
    get order_url(@order)
    assert_equal [ r2.id, r4.id, @orderpart.id, r3.id ], listed_orderpart_ids
  end

  test "a row without a sno is listed as sno 0" do
    r2 = part_row("A002", 5)
    r_nil = part_row("A005", nil)
    get order_url(@order)
    assert_equal [ r_nil.id, r2.id, @orderpart.id ], listed_orderpart_ids
  end

  test "a negative sno comes before a row without a sno, which counts as 0" do
    r_negative = part_row("A002", -10)
    r_nil = part_row("A005", nil)
    get order_url(@order)
    assert_equal [ r_negative.id, r_nil.id, @orderpart.id ], listed_orderpart_ids
  end

  test "changing the sno on the edit screen moves the row on the order screen" do
    r2 = part_row("A002", 5)
    r3 = part_row("A003", 20)
    get order_url(@order)
    assert_equal [ r2.id, @orderpart.id, r3.id ], listed_orderpart_ids

    patch orderpart_url(r3), params: { orderpart: { sno: "1" } }
    get order_url(@order)
    assert_equal [ r3.id, r2.id, @orderpart.id ], listed_orderpart_ids

    patch orderpart_url(@orderpart), params: { orderpart: { sno: "99" } }
    get order_url(@order)
    assert_equal [ r3.id, r2.id, @orderpart.id ], listed_orderpart_ids
  end

  test "the groups stay in place and each group is sorted by sno" do
    a_late = part_row("A002", 50)
    unknown_late = Orderpart.create!(mno: @order.mno, sno: 9, partno: "NOMASTER2", qty: 1, unitpd: 10, irate: 1.0)
    unknown_early = Orderpart.create!(mno: @order.mno, sno: 1, partno: "NOMASTER1", qty: 1, unitpd: 10, irate: 1.0)
    get order_url(@order)
    # A部品(部品台帳にある)が先、部品番号不明は後ろ。それぞれ順順
    assert_equal [ @orderpart.id, a_late.id, unknown_early.id, unknown_late.id ], listed_orderpart_ids
  end

  test "the part rows without a part number are also listed in sno order" do
    NOrderpart.create!(mno: @order.mno, sno: 30, partsname: "あとの部品名", qty: 1, tvalid: 1)
    NOrderpart.create!(mno: @order.mno, sno: 3, partsname: "さきの部品名", qty: 1, tvalid: 1)
    NOrderpart.create!(mno: @order.mno, sno: 3, partsname: "同じ順のあと", qty: 1, tvalid: 1)
    get order_url(@order)
    names = [ "さきの部品名", "同じ順のあと", "あとの部品名" ]
    positions = names.map { |name| response.body.index(name) }
    assert positions.all?, "部品名が表示されていない: #{positions.inspect}"
    assert_equal positions.sort, positions
  end


  test "the market price form refuses the price of an A part row" do
    patch orderpart_url(@orderpart), params: { orderpart: { unitpd: "1" } }
    assert_response :unprocessable_entity
    assert_equal 1228, @orderpart.reload.unitpd
  end

  test "the price that was changed shows in the order detail" do
    Kepart.create!(pcode: "KE-PRICE3~", newprice: 100)
    row = Orderpart.create!(mno: @order.mno, sno: 32, partno: "KE-PRICE3~", qty: 2, unitpd: 0, irate: 1.0)
    patch orderpart_url(row), params: { orderpart: { unitpd: "3000" } }
    get order_url(@order)
    tr = css_select("tr").find { |t| t.css("td a").map(&:text).include?("KE-PRICE3~") }
    cells = tr.css("td").map { |td| td.text.strip }
    assert_includes cells, "3,000"
    assert_includes cells, "6,000"
  end
  # Ｂ部品詳細編集（旧 partsin22.asp）
  def b_row(code: "KE-B1~", **attrs)
    Kepart.create!(pcode: code, jname: "Ｂの和名", ename: "B ENGLISH", newprice: 100)
    Orderpart.create!({ mno: @order.mno, sno: 30, partno: code, qty: 2, unitpd: 500, irate: 1.0, itemno: "7", info: "Ｂの備考" }.merge(attrs))
  end

  test "the A and B part edit screens are shown from the top even when reloaded" do
    [ b_row, @orderpart ].each do |row|
      get edit_orderpart_url(row)
      assert_select "[data-controller=scroll-to-top]", count: 1
    end
  end

  test "a B part row opens the B part detail edit screen, an A part row the A part detail edit screen" do
    row = b_row
    get edit_orderpart_url(row)
    assert_response :success
    assert_select "title", /Ｂ部品詳細編集/
    get edit_orderpart_url(@orderpart)
    assert_select "title", /Ａ部品詳細編集/
  end

  test "the B part detail edit screen shows the row like the old partsin22" do
    row = b_row
    get edit_orderpart_url(row)
    headings = css_select("th").map { |th| th.text.strip }
    %w[順 部品コード ItemNo 名称 備考 単位 数量 重量 時価 金額 新価格 掛け率 単純計算単価 計算後単価(上) 計算後単価(捨)].each do |heading|
      assert_includes headings, heading
    end
    assert_select "a[href=?]", kepart_path(Kepart.find_by!(pcode: "KE-B1~")), text: "KE-B1~"
    cells = css_select("tr").find { |tr| tr.css("td a").map(&:text).include?("KE-B1~") }.css("td").map { |td| td.text.strip }
    assert_includes cells, "500"
    assert_includes cells, "1,000"
    assert_includes cells, "Ｂの備考"
  end

  test "the B part detail edit screen has one form for each item with the buttons of the old screen" do
    row = b_row
    get edit_orderpart_url(row)
    { sno: "順変更", itemno: "ItemNo登録", jname: "和文名称変更登録", ename: "英文名称変更登録", info: "備考登録", qty: "数量入力",
      unitpd: "時価登録", irate: "個別掛率登録" }.each do |field, button|
      assert_select "form[action=?][method=post]", orderpart_path(row) do
        assert_select "input[name=?]", "orderpart[#{field}]"
        assert_select "input[type=submit][value=?]", button
      end
    end
    assert_select "input[name=?][value=?]", "orderpart[jname]", "Ｂの和名"
    assert_select "input[name=?][value=?]", "orderpart[ename]", "B ENGLISH"
    assert_select "input[name=?][value=?]", "orderpart[unitpd]", "500"
    # 数量の選択表は 0〜139（7段）
    assert_equal 140, css_select("table.qty-grid button").size
    assert_select "table.qty-grid button[value=?]", "139"
    assert_select "span.TB12", text: /名称は、Ｂ部品台帳の名称を変更します/
    assert_select "form[action=?][data-turbo-confirm] button, form[action=?][data-turbo-confirm] input[type=submit]", orderpart_path(row), orderpart_path(row), text: /この部品を削除する/
    assert_select "a[href=?]", stockb_maintenance_path(partno: "KE-B1~"), text: "部品在庫参照"
  end

  test "the A part edit screen has no market price, individual rate or name forms" do
    get edit_orderpart_url(@orderpart)
    %w[unitpd irate jname ename].each { |field| assert_select "input[name=?]", "orderpart[#{field}]", count: 0 }
  end

  test "the market price form changes the price of a B part row and goes back to the order screen" do
    row = b_row(unitpd: 0)
    patch orderpart_url(row), params: { orderpart: { unitpd: "2500" } }
    assert_response :see_other
    assert_redirected_to order_url(@order, row: "orderpart_#{row.id}")
    assert_equal "部品 KE-B1~ の時価を登録しました。", flash[:notice]
    assert_equal [ 2500, 5000 ], row.reload.then { |r| [ r.unitpd, r.totala ] }
    follow_redirect!
    assert_select ".alert-success", /部品 KE-B1~ の時価を登録しました。/
  end

  test "the individual rate form changes the rate of the row" do
    row = b_row
    patch orderpart_url(row), params: { orderpart: { irate: "1.2" } }
    assert_equal "部品 KE-B1~ の個別掛け率を登録しました。", flash[:notice]
    assert_in_delta 1.2, row.reload.irate
  end

  test "the name forms change the B part master and the name shows again on the screen" do
    row = b_row
    patch orderpart_url(row), params: { orderpart: { jname: "書き換えた和名" } }
    assert_equal "部品 KE-B1~ の和文名称を登録しました。", flash[:notice]
    assert_equal "書き換えた和名", Kepart.find_by!(pcode: "KE-B1~").jname
    get edit_orderpart_url(row)
    assert_select "input[name=?][value=?]", "orderpart[jname]", "書き換えた和名"
  end

  test "a wrong value on the B part edit screen shows the message on the same screen and changes nothing" do
    row = b_row
    patch orderpart_url(row), params: { orderpart: { unitpd: "abc" } }
    assert_response :unprocessable_entity
    assert_select "title", /Ｂ部品詳細編集/
    assert_select ".alert-error, .alert", text: /時価は 0 から 2000000000 の整数/
    assert_equal 500, row.reload.unitpd
    patch orderpart_url(row), params: { orderpart: { irate: "x" } }
    assert_response :unprocessable_entity
    assert_select "title", /Ｂ部品詳細編集/
  end

  test "the order detail links the part codes of A parts and B parts to their detail edit screens" do
    row = b_row(code: "KE-B2~")
    get order_url(@order)
    link = css_select("td a").find { |a| a.text == "KE-B2~" }
    assert_equal edit_orderpart_path(row), link["href"]
    a_link = css_select("td a").find { |a| a.text == "A001" }
    assert_equal edit_orderpart_path(@orderpart), a_link["href"]
    # Ａ部品台帳の定義（Ａ部品メンテナンス）へは、Ａ部品詳細編集の部品コードから行く
    get edit_orderpart_url(@orderpart)
    assert_select "a[href=?]", part_path(@part), text: "A001"
  end
  # 「この部品を在庫から引き当て、在庫数を減算する」（旧 partsin2.asp → zaikoout.asp）
  test "the A part detail edit screen has the button that opens the stock out screen of this part for this order" do
    get edit_orderpart_url(@orderpart)
    # 出庫数の初期値として、この明細の数量を渡す
    assert_select "a[href=?]", stock_out_path(partno: "A001", mno: @order.mno, num: @orderpart.qty), text: "この部品を在庫から引き当て、在庫数を減算する"
    # 在庫の状況を見る既存のボタンも、そのまま
    assert_select "a[href=?]", stock_maintenance_path(partno: "A001"), text: "この部品の在庫状況"
  end

  test "the button opens the stock out screen with the part and the shipping destination of the order filled in" do
    Stock.create!(partno: "A001", num: 5, irprice: 100, ikubun: 1)
    get stock_out_url(partno: "A001", mno: @order.mno)
    assert_response :success
    assert_select "input[name=mno][value=?]", @order.mno.to_s
    assert_select "input[name=ship][value=?]", "第一丸"
  end

  test "a row whose part is in no master, and a B part row, have no button to take the part out of the stock" do
    row = Orderpart.create!(mno: @order.mno, sno: 20, partno: "NOMASTER", qty: 1, unitpd: 10, irate: 1.0)
    get edit_orderpart_url(row)
    assert_select "a", text: /在庫から引き当て/, count: 0
    Kepart.create!(pcode: "KE-OUT~", newprice: 1)
    b_row = Orderpart.create!(mno: @order.mno, sno: 30, partno: "KE-OUT~", qty: 1, unitpd: 1, irate: 1.0)
    get edit_orderpart_url(b_row)
    assert_select "a", text: /在庫から引き当て/, count: 0
    assert_select "a[href=?]", stockb_maintenance_path(partno: "KE-OUT~"), text: "部品在庫参照"
  end
  test "the quantity of the row is the first value of the quantity to take out, and the quantity that was changed is passed" do
    patch orderpart_url(@orderpart), params: { orderpart: { qty: "7" } }
    get edit_orderpart_url(@orderpart)
    assert_select "a[href=?]", stock_out_path(partno: "A001", mno: @order.mno, num: 7), text: /在庫から引き当て/
    follow = css_select("a").find { |a| a.text.include?("在庫から引き当て") }["href"]
    get follow
    assert_select "input[name=num][value=7]"
  end

  test "a row with the quantity 0 opens the stock out screen with an empty quantity" do
    patch orderpart_url(@orderpart), params: { orderpart: { qty: "0" } }
    get edit_orderpart_url(@orderpart)
    get css_select("a").find { |a| a.text.include?("在庫から引き当て") }["href"]
    assert_select "input[name=num]:not([value])"
  end
end
