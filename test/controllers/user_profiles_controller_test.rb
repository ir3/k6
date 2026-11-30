require "test_helper"

class UserProfilesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = users(:one)
    @user_profile = user_profiles(:one)
    sign_in_as @admin
  end

  test "should get index" do
    get user_profiles_url
    assert_response :success
  end

  test "should get new" do
    get new_user_profile_url
    assert_response :success
  end

  test "should show user_profile" do
    get user_profile_url(@user_profile)
    assert_response :success
  end

  test "should get edit" do
    get edit_user_profile_url(@user_profile)
    assert_response :success
  end

  test "should update user_profile" do
    patch user_profile_url(@user_profile), params: { user_profile: { firstname: "Updated", lastname: "Name" } }
    assert_redirected_to user_profile_url(@user_profile)
  end

  test "should destroy user_profile" do
    assert_difference("UserProfile.count", -1) do
      delete user_profile_url(user_profiles(:two))
    end
    assert_redirected_to user_profiles_url
  end
  # 権限は選択式（打ち込みだと、大文字・全角・前後の空白などで検証エラーになり、500 エラーになっていた）
  test "the admin chooses the role from a list of the four roles, with the current role selected" do
    profile = user_profiles(:two) # online
    get edit_user_profile_url(profile)
    assert_response :success
    assert_select "select[name=?]", "user_profile[state]" do
      assert_select "option", count: 4
      assert_select "option[value=offline]", text: "offline（利用停止）"
      assert_select "option[value=online][selected]", text: "online（一般）"
      assert_select "option[value=manager]", text: "manager（マネージャー）"
      assert_select "option[value=admin]", text: "admin（管理者）"
    end
    assert_select "input[type=text][name=?]", "user_profile[state]", count: 0
  end

  test "the admin changes the role from online to manager" do
    profile = user_profiles(:two)
    patch user_profile_url(profile), params: { user_profile: { lastname: profile.lastname, firstname: profile.firstname, state: "manager" } }
    assert_response :see_other
    assert_redirected_to user_profile_url(profile)
    assert_equal "manager", profile.reload.state
    follow_redirect!
    assert_response :success
  end

  test "the options are the roles of the model" do
    assert_equal UserProfile.states.keys, UserProfile.state_options.map(&:last)
  end

  test "someone who is not an admin does not see the role list and cannot change the role" do
    delete session_url
    sign_in_as users(:two)
    own = user_profiles(:two)
    get edit_user_profile_url(own)
    assert_response :success
    assert_select "select[name=?]", "user_profile[state]", count: 0
    patch user_profile_url(own), params: { user_profile: { lastname: own.lastname, firstname: own.firstname, state: "admin" } }
    assert_equal "online", own.reload.state
  end
  # 登録に失敗したら、500 エラーにせず、編集画面をエラーメッセージ付きで出し直す
  test "a name longer than 20 characters shows the edit page again with the error" do
    profile = user_profiles(:two)
    patch user_profile_url(profile), params: { user_profile: { lastname: "あ" * 21, firstname: profile.firstname, state: "online" } }
    assert_response :unprocessable_entity
    assert_select ".alert-error li", text: "姓は20文字以内で入力してください"
    assert_select "input[name=?][value=?]", "user_profile[lastname]", "あ" * 21
    assert_select "td", text: "User" # 2列目は保存されている姓のまま
    assert_select "td", text: users(:two).email_address
    assert_equal "User", profile.reload.lastname
  end

  test "a role that is not in the list shows the edit page again with the error" do
    profile = user_profiles(:two)
    patch user_profile_url(profile), params: { user_profile: { state: "Manager" } }
    assert_response :unprocessable_entity
    assert_select ".alert-error li", text: "権限は一覧にありません"
    assert_equal "online", profile.reload.state
  end

  # 画面の id はプロフィールの id。ユーザの id とずれていても、そのプロフィールの人の画面を出す
  test "the pages use the profile id even when it differs from the user id" do
    user = User.create!(email_address: "shifted@example.com", password: "password")
    profile = UserProfile.create!(id: user.id + 1000, user: user, lastname: "Shifted", firstname: "Person", state: :online)
    assert_not_equal user.id, profile.id

    get user_profile_url(profile)
    assert_response :success
    assert_select "td", text: "shifted@example.com"
    assert_select "tr[data-row-link-url-value=?]", user_profile_path(profile)

    get edit_user_profile_url(profile)
    assert_response :success
    assert_select "td", text: "shifted@example.com"
    assert_select "form[action=?]", user_profile_path(profile)

    get user_profiles_url
    assert_select "tr[data-row-link-url-value=?]", user_profile_path(profile)

    patch user_profile_url(profile), params: { user_profile: { state: "manager" } }
    assert_redirected_to user_profile_url(profile)
    assert_equal "manager", profile.reload.state
  end
  # プロフィールの表示は、管理者・マネージャーは全員の、一般ユーザは自分のだけ
  test "someone who is not an admin or a manager sees only their own profile" do
    delete session_url
    sign_in_as users(:two)
    get user_profile_url(user_profiles(:one))
    assert_redirected_to user_profile_url(user_profiles(:two)) # 戻り先は自分のプロフィール
    assert_equal "自分のプロフィールのみ表示できます。", flash[:alert]

    get user_profile_url(user_profiles(:two))
    assert_response :success
    assert_select "td", text: users(:two).email_address
  end

  test "a manager sees the profiles of others" do
    user_profiles(:two).update!(state: :manager)
    delete session_url
    sign_in_as users(:two)
    get user_profile_url(user_profiles(:one))
    assert_response :success
    assert_select "td", text: users(:one).email_address
  end
  test "someone who is not an admin goes back to their own profile from the pages they may not open" do
    delete session_url
    sign_in_as users(:two)
    own = user_profile_url(user_profiles(:two))

    get user_profiles_url
    assert_redirected_to own
    assert_equal "管理者のみアクセスできます。", flash[:alert]

    get edit_user_profile_url(user_profiles(:one))
    assert_redirected_to own
    assert_equal "自分のプロフィールのみ編集できます。", flash[:alert]

    assert_no_difference("UserProfile.count") { delete user_profile_url(user_profiles(:one)) }
    assert_redirected_to own
  end
end
