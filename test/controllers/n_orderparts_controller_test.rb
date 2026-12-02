require "test_helper"

# 部品番号無or未確定分詳細編集（n_orderparts#edit / update / destroy。旧 partsin23.asp）のテスト
class NOrderpartsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @order = Order.create!(mno: 202611001, adlist_id: 1, shipname: "第一丸", country: "日本", irate2: 1.2)
    @row = NOrderpart.create!(mno: @order.mno, sno: 40, partsname: "作業費", info: "元の備考", mark: "○", itemno: "7",
                              qty: 2, unitpd: 1000, rate: 0, totala: 2000, weight: 1.5, tvalid: 1)
  end

  def patch_field(**attrs)
    patch n_orderpart_url(@row), params: { n_orderpart: attrs }
  end

  test "the sno of a row without a part number on the order screen links to the edit screen" do
    get order_url(@order)
    assert_select "a[href=?]", edit_n_orderpart_path(@row), text: "40"
  end

  test "a row without a sno still has a link, and a deleted row has none" do
    @row.update!(sno: nil)
    deleted = NOrderpart.create!(mno: @order.mno, sno: 50, partsname: "取り消した", qty: 1, tvalid: 0)
    get order_url(@order)
    assert_select "a[href=?]", edit_n_orderpart_path(@row), text: "-"
    assert_select "a[href=?]", edit_n_orderpart_path(deleted), count: 0
  end

  test "the order screen scrolls to the row given by ?row=" do
    get order_url(@order, row: "n_orderpart_#{@row.id}")
    assert_select "tr#n_orderpart_#{@row.id}"
    assert_select "table[data-controller=scroll-to-row][data-scroll-to-row-id-value=?]", "n_orderpart_#{@row.id}"

    get order_url(@order)
    assert_select "[data-controller=scroll-to-row]", count: 0
  end

  test "edit shows the row, the price calculation and the forms" do
    get edit_n_orderpart_url(@row)
    assert_response :success
    assert_select "title", /部品番号無or未確定分詳細編集/
    assert_select "span", text: /取引No\. 202611001/
    assert_select "a[href=?]", order_path(@order), text: "注文部品詳細へ戻る"
    # 「更新」で開き直しても、一番上から見せる
    assert_select "[data-controller=scroll-to-top]", count: 1
    assert_select "td", text: "作業費"
    assert_select "td", text: "元の備考"
    assert_select "td", text: "○"
    assert_select "td", text: "1.5"
    # 個別掛け率が0なので、注文のＢ部品共通掛け率1.2。単価 1,000 × 1.2 = 1,200、金額 1,200 × 2 = 2,400
    assert_select "td", text: "1,000"
    assert_select "td", text: /1\.2/
    assert_select "span", text: "（注文のＢ部品共通掛け率）"
    assert_select "td", text: "1,200", count: 2
    assert_select "td", text: "2,400"
    %w[sno partsname info weight qty mark itemno unitpd rate].each do |field|
      assert_select "input[name=?]", "n_orderpart[#{field}]"
    end
    # 名称は今の値が入っていて、空にはできない
    assert_select "input[name=?][value=?][required]", "n_orderpart[partsname]", "作業費"
    assert_select "input[type=submit][value=?]", "名称登録"
    # 数量の早押しは 0〜139
    assert_select "button[name=?]", "n_orderpart[qty]", count: 140
    assert_select "button.bg-warning", text: "2"
    assert_select "form[action=?] input[name=_method][value=delete]", n_orderpart_path(@row)
  end

  test "the own rate is used when it is larger than 0" do
    @row.update!(rate: 1.5)
    get edit_n_orderpart_url(@row)
    assert_select "span", text: "（個別掛け率）"
    assert_select "td", text: "1,500", count: 2
    assert_select "td", text: "3,000"
  end

  test "each field is saved one at a time and goes back to the order screen" do
    {
      sno: [ "15", 15 ], info: [ "  新しい備考　", "新しい備考" ], weight: [ "２.５", 2.5 ], mark: [ "Δ", "Δ" ],
      itemno: [ "12-3", "12-3" ], rate: [ "1.25", 1.25 ]
    }.each do |field, (input, expected)|
      patch_field(field => input)
      assert_redirected_to order_url(@order, row: "n_orderpart_#{@row.id}")
      assert_equal 303, response.status
      assert_equal "部品「作業費」の#{NOrderpartEditor::LABELS.fetch(field)}を登録しました。", flash[:notice]
      assert_equal expected, @row.reload.public_send(field), field
    end
    follow_redirect!
    assert_select ".alert-success", /部品「作業費」の個別掛け率を登録しました。/
  end

  test "the name can be changed, and the notice shows the new name" do
    patch_field(partsname: "　出張作業費\tＡ式\n")
    assert_redirected_to order_url(@order, row: "n_orderpart_#{@row.id}")
    # 前後の空白(全角を含む)は除き、中の改行やタブは空白にする。全角の文字はそのまま
    assert_equal "出張作業費 Ａ式", @row.reload.partsname
    assert_equal "部品「出張作業費 Ａ式」の名称を登録しました。", flash[:notice]
    # ほかの項目は変わらない
    assert_equal [ 40, "元の備考", 2.0, 1000, 2000 ], [ @row.sno, @row.info, @row.qty, @row.unitpd, @row.totala ]

    get order_url(@order)
    assert_select "tr#n_orderpart_#{@row.id} td", text: "出張作業費 Ａ式"
  end

  test "the name cannot be emptied and has a maximum length" do
    [ "", "  ", "　\n" ].each do |blank|
      patch_field(partsname: blank)
      assert_response :unprocessable_entity
      assert_select ".alert", /名称を入力してください。/
    end
    patch_field(partsname: "あ" * 101)
    assert_response :unprocessable_entity
    assert_select ".alert", /名称は 100 文字以内で入力してください。/
    assert_equal "作業費", @row.reload.partsname

    # ちょうど 100 文字は登録できる
    patch_field(partsname: "あ" * 100)
    assert_equal 100, @row.reload.partsname.length
  end

  test "update goes back to the order list when the order is not found" do
    @order.destroy!
    patch_field(sno: "15")
    assert_redirected_to orders_url
    assert_equal 15, @row.reload.sno
  end

  test "the quantity and the price recalculate the stored total" do
    patch_field(qty: "3.5")
    assert_equal 3.5, @row.reload.qty
    assert_equal 3500, @row.totala

    patch_field(unitpd: "-200")
    assert_equal(-200, @row.reload.unitpd)
    assert_equal(-700, @row.totala)

    # 数量の早押し
    patch n_orderpart_url(@row), params: { n_orderpart: { qty: "0" } }
    assert_equal 0, @row.reload.qty
    assert_equal 0, @row.totala
  end

  test "an empty text clears it" do
    patch_field(mark: "")
    assert_nil @row.reload.mark
  end

  test "invalid values are refused and the edit screen is shown again" do
    [
      [ { sno: "1.5" }, "順は -99999 から 99999 の整数で入力してください。" ],
      [ { qty: "abc" }, "数量は -999999 から 999999 の数で入力してください。" ],
      [ { weight: "-1" }, "重量は 0 から 999999 の数で入力してください。" ],
      [ { rate: "1001" }, "個別掛け率は 0 から 1000 の数で入力してください。" ],
      [ { unitpd: "" }, "単価は -2000000000 から 2000000000 の整数で入力してください。" ],
      [ { mark: "あ" * 11 }, "Markは 10 文字以内で入力してください。" ],
      [ {}, "登録する項目がありません。" ]
    ].each do |attrs, message|
      patch_field(**attrs)
      assert_response :unprocessable_entity
      assert_select ".alert", /#{Regexp.escape(message)}/
    end
    @row.reload
    assert_equal [ 40, 2.0, 1.5, 0.0, 1000, "○" ], [ @row.sno, @row.qty, @row.weight, @row.rate, @row.unitpd, @row.mark ]
  end

  test "delete marks the row as deleted like the old screen and goes back to the order" do
    assert_no_difference -> { NOrderpart.count } do
      delete n_orderpart_url(@row)
    end
    assert_redirected_to order_url(@order, row: "n_orderpart_#{@row.id}")
    assert_equal "部品「作業費」を削除しました。", flash[:notice]
    assert_equal 0, @row.reload.tvalid
  end

  test "a deleted row cannot be edited" do
    @row.update!(tvalid: 0)
    get edit_n_orderpart_url(@row)
    assert_response :success
    assert_select "p", text: /この部品は削除済みです/
    assert_select "input[name=?]", "n_orderpart[qty]", count: 0

    patch_field(qty: "5")
    assert_response :unprocessable_entity
    assert_select ".alert", /この部品は削除済みです。/
    assert_equal 2.0, @row.reload.qty
  end
end
