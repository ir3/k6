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
end
