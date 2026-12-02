require "test_helper"

# 部品使用取引船一覧（part_uses#index。旧 partsuselist.asp）とメニューの「部品使用船検索」のテスト
class PartUsesControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in_as users(:one)
    @part = Part.create!(pcode: "A001", form: "6L28HX", jname: "ガスケット", ename: "GASKET", newprice: 12_000, sel_unit: "10", weightkg: 0.235, munit: 2)
    @o1 = Order.create!(mno: 202611001, adlist_id: 1, shipname: "第一丸", country: "日本", irate2: 1.2)
    @o2 = Order.create!(mno: 202611005, adlist_id: 1, shipname: "第二丸", country: "日本", irate2: 1.2)
    @o3 = Order.create!(mno: 202610009, adlist_id: 1, shipname: "第三丸", country: "日本", irate2: 1.2)
    Orderpart.create!(mno: 202611001, sno: 10, partno: "A001", qty: 1)
    Orderpart.create!(mno: 202611005, sno: 10, partno: "A001", qty: 2)
    Orderpart.create!(mno: 202611005, sno: 20, partno: "A001", qty: 1) # 同じ取引に同じ部品が2行
    Orderpart.create!(mno: 202610009, sno: 10, partno: "A001", qty: 3)
    Orderpart.create!(mno: 202610009, sno: 20, partno: "A002", qty: 3) # 別の部品
  end

  def mnos_listed
    css_select("table.list-table tbody tr").map { |tr| tr.at_css("td").text.strip.to_i }
  end

  test "someone who is not signed in is sent to the login screen" do
    delete session_url
    get part_uses_url(parts: "A001")
    assert_redirected_to new_session_url(format: :html)
  end

  test "the menu has a box and a button for the part use search after the content search" do
    get menu_url
    assert_select "form[method=get][action=?]", part_uses_path do
      assert_select "input[name=parts][type=text]"
      assert_select "input[type=submit][value=?]", "部品使用船検索"
    end
    # 「内容検索」のフォームのすぐ次の枠
    forms = css_select("td form").map { |form| form["action"] }
    assert_equal orders_search_path, forms[forms.index(part_uses_path) - 1]
  end

  test "it lists the orders that used the part, newest MNo first, one row for each order" do
    get part_uses_url(parts: "A001")
    assert_response :success
    assert_select "title", /部品使用取引船一覧/
    # 取引管理No.の新しい順。202611005 には同じ部品が2行あるが、1行にする
    assert_equal [ 202611005, 202611001, 202610009 ], mnos_listed
    assert_select "table.list-table td", text: "第二丸"
    assert_select "table.list-table td", text: "第一丸"
    assert_select "td", text: "ガスケット"
    assert_select "td", text: "A001"
    assert_select "p", text: /3 件/
  end

  test "orders that share one MNo each get a row, like the join of the old query" do
    # 実データでは、同じ取引管理No.の注文が複数ある（船名が違うこともある）
    twin = Order.create!(mno: 202611005, adlist_id: 1, shipname: "第二丸の別件", country: "日本", irate2: 1.2)
    get part_uses_url(parts: "A001")
    assert_equal [ 202611005, 202611005, 202611001, 202610009 ], mnos_listed
    assert_select "table.list-table td", text: "第二丸の別件"
    assert_select "table.list-table td", text: "第二丸"
    row_urls = css_select("table.list-table tbody tr").map { |tr| tr["data-row-link-url-value"] }
    assert_includes row_urls, order_path(twin)
    assert_includes row_urls, order_path(@o2)
    assert_select "p", text: /4 件/
  end

  # 部品の情報の表（見出しの行と、中身の行）の、各セルの文字
  def part_info
    table = css_select("table").first
    [ table.css("th").map { |th| th.text.strip }, table.css("td").map { |td| td.text.strip } ]
  end

  test "the part is shown on one row with the columns of the B part stock list except the stock" do
    get part_uses_url(parts: "A001")
    headers, cells = part_info
    assert_equal %w[部品コード 型式 和文名称 英文名称 販売単価 販売単位 重量(kg) 計測単位], headers
    assert_equal [ "A001", "6L28HX", "ガスケット", "GASKET", "12,000", "10", "0.235", "2" ], cells
    assert_select "table:first-of-type tr", count: 2 # 見出しの行と中身の行だけ（1行に収める）
  end

  test "a B part with a tilde shows the size in place of the form" do
    Kepart.create!(pcode: "E500~", form: "型式T", size: "50A", jname: "和名T", ename: "NAME T", newprice: 80)
    Orderpart.create!(mno: 202611001, sno: 30, partno: "E500~", qty: 1)
    get part_uses_url(parts: "E500~")
    headers, cells = part_info
    assert_equal "寸法", headers[1]
    assert_equal [ "E500~", "50A", "和名T", "NAME T", "80", "", "", "" ], cells
  end

  test "the information of a part that is not in the ledger is blank except the code" do
    Orderpart.create!(mno: 202611001, sno: 40, partno: "X-9", qty: 1)
    get part_uses_url(parts: "X-9")
    _headers, cells = part_info
    assert_equal [ "X-9", "", "", "", "", "", "", "" ], cells
  end

  # 注文の一覧の表（取引管理No.・船名・取引先・機番・型式・更新日時）の、各行のセルの文字
  def list_cells
    css_select("table.list-table tbody tr").map { |tr| tr.css("td").map { |td| td.text.strip } }
  end

  test "each row shows the ship, the company, the engine number, the type and the update time" do
    Adlist.create!(no: "9001", company: "テスト海運株式会社", section: "工務部", ruby: "てすと")
    Adlist.create!(no: "9002", company: "別の会社", ruby: "べつ")
    @o2.update_columns(adlist_id: 9001, engno: "E-1234", etype: "6L28HX", updated_at: Time.zone.local(2026, 11, 30, 9, 5))
    @o1.update_columns(adlist_id: 9002, engno: "E-99", etype: "6M31")
    get part_uses_url(parts: "A001")
    assert_equal %w[取引管理No. 船名 取引先 機番 型式 更新日時], css_select("table.list-table thead th").map { |th| th.text.strip }
    rows = list_cells
    # 202611005（第二丸）: 会社名と部課名。取引管理No.の新しい順
    assert_equal [ "202611005", "第二丸", "テスト海運株式会社 工務部", "E-1234", "6L28HX", "2026/11/30 09:05" ], rows[0]
    assert_equal [ "202611001", "第一丸", "別の会社", "E-99", "6M31" ], rows[1].first(5)
    # 取引先台帳に無い取引先は空欄
    assert_equal [ "202610009", "第三丸", "", "", "" ], rows[2].first(5)
  end

  test "the companies are looked up all at once, not for each row" do
    Adlist.create!(no: "9001", company: "テスト海運株式会社", ruby: "てすと")
    Order.where(mno: [ 202611001, 202611005, 202610009 ]).update_all(adlist_id: 9001)
    queries = []
    counter = ->(*, payload) { queries << payload[:sql] if payload[:sql].match?(/FROM "adlists"/) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { get part_uses_url(parts: "A001") }
    assert_equal 1, queries.size
    assert_equal [ "テスト海運株式会社" ], list_cells.map { |cells| cells[2] }.uniq
  end

  test "a row opens the order screen of the order" do
    get part_uses_url(parts: "A001")
    row = css_select("table.list-table tbody tr").first
    assert_equal order_path(@o2), row["data-row-link-url-value"]
    assert_select "table.list-table td a[href=?]", order_path(@o2), text: "202611005"
  end

  test "the part code ignores the case and the spaces around it" do
    get part_uses_url(parts: "  a001 ")
    assert_response :success
    assert_equal 3, mnos_listed.size
    assert_select "td", text: "A001"
  end

  test "an order that is deleted, and a part row that is deleted, are not listed" do
    @o1.update!(deleted_at: Time.current)
    Orderpart.unscoped.where(mno: 202610009, partno: "A001").update_all(deleted_at: Time.current)
    get part_uses_url(parts: "A001")
    assert_equal [ 202611005 ], mnos_listed
  end

  test "a part of the B part ledger is found too" do
    Kepart.create!(pcode: "E500~", jname: "和名B", newprice: 80)
    Orderpart.create!(mno: 202611001, sno: 30, partno: "E500~", qty: 1)
    get part_uses_url(parts: "E500~")
    assert_response :success
    assert_select "td", text: "和名B"
    assert_equal [ 202611001 ], mnos_listed
  end

  test "a part that nobody used says so" do
    Part.create!(pcode: "A003", jname: "未使用品", newprice: 1)
    get part_uses_url(parts: "A003")
    assert_response :success
    assert_select "td", text: "未使用品"
    assert_select "p", text: /この部品を使った取引はありません/
    assert_select "table.list-table", count: 0
  end

  test "a part that is not in the ledger but was ordered is listed without a name" do
    Orderpart.create!(mno: 202611001, sno: 40, partno: "X-9", qty: 1)
    get part_uses_url(parts: "X-9")
    assert_response :success
    assert_equal [ 202611001 ], mnos_listed
    assert_select "td", text: "X-9"
  end

  test "an empty part code or an unknown one goes back to the menu with a message" do
    get part_uses_url(parts: "  ")
    assert_redirected_to menu_url
    assert_equal "部品コードを入力してください。", flash[:alert]

    get part_uses_url
    assert_redirected_to menu_url

    get part_uses_url(parts: "NOPE")
    assert_redirected_to menu_url
    assert_match(/NOPE/, flash[:alert])
  end
end
