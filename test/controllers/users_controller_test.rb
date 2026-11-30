require "test_helper"

class UsersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:one)
    @user = users(:two)
    sign_in_as @admin
  end

  test "should get index" do
    get users_url
    assert_response :success
  end

  test "should show user" do
    get user_url(@user)
    assert_response :success
  end

  test "should get edit" do
    get edit_user_url(@user)
    assert_response :success
  end

  test "should update user" do
    patch user_url(@user), params: { user: { email_address: @user.email_address } }
    assert_redirected_to user_url(@user)
  end

  test "should destroy user (soft delete)" do
    delete user_url(@user)
    assert_redirected_to users_url
    assert_equal "offline", @user.user_profile.reload.state
  end
  # 見るのは、管理者・マネージャーは全員、一般ユーザは自分だけ。
  # メールアドレスの書き換えと利用停止は、管理者・マネージャーだけ。許されない画面は、自分のプロフィールに戻す
  test "someone who is not an admin or a manager sees only themselves" do
    sign_in_again_as users(:two)
    get user_url(@admin)
    assert_redirected_to user_profile_url(user_profiles(:two))
    assert_equal "自分のユーザ情報のみ表示できます。", flash[:alert]

    get user_url(users(:two))
    assert_response :success
    assert_select "td", text: users(:two).email_address

    get users_url
    assert_response :success
    assert_select "tr[data-row-link-url-value]", count: 1
    assert_select "tr[data-row-link-url-value=?]", user_path(users(:two))
  end

  test "someone who is not an admin or a manager cannot change an email address or stop a user" do
    sign_in_again_as users(:two)
    own = user_profile_url(user_profiles(:two))

    get edit_user_url(@admin)
    assert_redirected_to own
    assert_equal "管理者・マネージャーのみ操作できます。", flash[:alert]

    patch user_url(@admin), params: { user: { email_address: "taken@example.com" } }
    assert_redirected_to own
    assert_equal "one@example.com", @admin.reload.email_address

    delete user_url(@admin)
    assert_redirected_to own
    assert_equal "admin", @admin.user_profile.reload.state

    # 自分の分も、画面のボタンと同じく、変えられない
    patch user_url(users(:two)), params: { user: { email_address: "mine@example.com" } }
    assert_redirected_to own
    assert_equal "two@example.com", users(:two).reload.email_address
  end

  test "a manager sees everyone and can change an email address and stop a user" do
    user_profiles(:two).update!(state: :manager)
    sign_in_again_as users(:two)
    other = User.create!(email_address: "other@example.com", password: "password")
    UserProfile.create!(user: other, state: :online)

    get users_url
    assert_select "tr[data-row-link-url-value]", count: User.count

    get user_url(@admin)
    assert_response :success
    assert_select "th", text: /利用開始/
    assert_select "td", text: @admin.user_profile.sign_in_at.strftime("%Y/%m/%d %H:%M:%S")

    # 利用開始・利用終了が空の人の画面も、500 エラーにしない
    get user_url(other)
    assert_response :success
    get edit_user_url(other)
    assert_response :success
    assert_select "th", text: /利用開始/
    assert_select "th", text: /利用終了/

    patch user_url(other), params: { user: { email_address: "changed@example.com" } }
    assert_redirected_to user_url(other)
    assert_equal "changed@example.com", other.reload.email_address

    delete user_url(other)
    assert_redirected_to users_url
    assert_equal "offline", other.user_profile.reload.state
  end

  private

    def sign_in_again_as(user)
      delete session_url
      sign_in_as user
    end
end
