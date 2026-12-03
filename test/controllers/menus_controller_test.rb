require "test_helper"

# メニュー。ログインしていないまま要求したら、HOME（ログインが要る）へ飛ばす。
class MenusControllerTest < ActionDispatch::IntegrationTest
  test "ログインしていないままメニューを要求すると HOME へ飛ぶ" do
    get menu_url
    assert_redirected_to welcom_index_url
  end

  test "ログインしていなければ、HOME からさらにログイン画面へ進む" do
    get menu_url
    follow_redirect!
    assert_redirected_to new_session_url(format: :html)
  end

  test "未ログインでメニューを要求したあと、ログイン後に戻る先はメニューにしない（HOME → メニューの通常の流れ）" do
    get menu_url
    follow_redirect!
    post session_url, params: { email_address: users(:one).email_address, password: "password" }
    # HOME で止まったあとにログインしたのだから、HOME へ戻る（HOME が自動でメニューへ進む）
    assert_redirected_to welcom_index_url
  end

  test "未ログインのメニューの更新（PATCH）も HOME へ飛ばし、設定は変えない" do
    assert_no_difference -> { Ksystem.count } do
      patch menu_tax_rate_url, params: { default_tax_rate: "20" }
    end
    assert_redirected_to welcom_index_url
    patch menu_sales_person_url, params: { sales_person: "誰か" }
    assert_redirected_to welcom_index_url
  end

  test "ログインしていればメニューが開く" do
    sign_in_as users(:one)
    get menu_url
    assert_response :success
  end
  test "メニューの内容の検索ボタンは「内容検索」" do
    sign_in_as users(:one)
    get menu_url
    assert_response :success
    assert_select "form[action=?]", orders_search_path do
      assert_select "input[name=keykind][value=memo]"
      assert_select "input[type=submit][value=?]", "内容検索"
    end
    assert_select "input[type=submit][value=?]", "メモ検索", count: 0
  end
# Ｂ部品コードは、Ａ部品コードを元にした「~」付きで10桁（例: A60670020~）。入力欄が9桁で止めると、入れられない
test "Ｂ部品コードの入力欄は、「~」付きの10桁まで入る" do
  sign_in_as users(:one)
  get menu_url
  { stockbs_path => "partno", keparts_path => "keyword" }.each do |action, name|
    forms = css_select("form[action='#{action}']")
    assert_operator forms.size, :>=, 1, action
    forms.each do |form|
      input = form.at_css("input[name=#{name}]")
      assert_equal "10", input["maxlength"], "#{action} の部品コード欄"
    end
  end
end

test "Ａ部品コードの入力欄は、9桁のまま" do
  sign_in_as users(:one)
  get menu_url
  { stocks_path => "partno", parts_path => "keyword" }.each do |action, name|
    css_select("form[action='#{action}']").each do |form|
      assert_equal "9", form.at_css("input[name=#{name}]")["maxlength"], action
    end
  end
end

  test "在庫管理のＢ部品の検索だけが、「~」を補う指定を送る" do
    sign_in_as users(:one)
    get menu_url
    assert_select "form[action=?] input[type=hidden][name=tilde][value='1']", stockbs_path, count: 2
    assert_select "input[name=tilde]", count: 2
  end
end
