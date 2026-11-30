# ユーザ・ユーザprofile の画面の、権限による見られる・変えられるの確認（UsersController / UserProfilesController）
#
# - 管理者・マネージャー（権限 manager(2) 以上）は、全員の画面を見られる
# - 一般ユーザは、自分の画面だけ
# 許されない画面を開いたら、メッセージを出して、自分のプロフィールの表示画面に戻す
module UserAccess
  extend ActiveSupport::Concern

  private

    # 権限が manager(2) 以上（admin(9) を含む）。権限の数値で比べる
    def manager_or_above?
      Current.user.user_profile&.read_attribute_before_type_cast(:state).to_i > 1
    end

    def admin?
      Current.user.user_profile&.admin? || false
    end

    # 許されない画面を開いたときの戻り先は、自分のプロフィール（トップはユーザ追加の画面で、ログイン中の人の戻り先に合わない）
    def deny_access(message)
      own_profile = Current.user.user_profile
      redirect_to (own_profile ? user_profile_path(own_profile) : menu_path), alert: message
    end
end
