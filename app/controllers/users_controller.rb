class UsersController < ApplicationController
  include UserAccess

  before_action :set_user, only: %i[ show edit update destroy ]
  # 見るのは、管理者・マネージャーは全員、一般ユーザは自分だけ。
  # メールアドレスの書き換え（編集・登録）と利用停止（登録抹消）は、管理者・マネージャーだけ（画面のボタンもマネージャー以上にだけ出している）。
  # 以前は編集・登録・抹消に確認が無く、URL を直接打てば、一般ユーザでも他の人のメールアドレスを変えたり利用停止にしたりできた
  before_action :authorize_view, only: %i[ show ]
  before_action :require_manager, only: %i[ edit update destroy ]

  # GET /users or /users.json（一般ユーザは自分だけの一覧）
  def index
    @users = manager_or_above? ? User.all : User.where(id: Current.user.id)
  end

  # GET /users/1 or /users/1.json
  def show
  end

  # GET /users/1/edit
  def edit
  end

  # PATCH/PUT /users/1 or /users/1.json
  def update
    respond_to do |format|
      if @user.update(user_params)
        format.html { redirect_to @user, notice: "User was successfully updated.", status: :see_other }
        format.json { render :show, status: :ok, location: @user }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @user.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /users/1 or /users/1.json
  def destroy
    # @user.destroy!
    @user.user_profile.state = "offline"
    @user.user_profile.save!
    respond_to do |format|
      format.html { redirect_to users_path, notice: "User was successfully destroyed.", status: :see_other }
      format.json { head :no_content }
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_user
      @user = User.find(params.expect(:id))
    end

    # Only allow a list of trusted parameters through.
    def user_params
      params.require(:user).permit(:email_address)
    end

    # 管理者・マネージャーは全員を、一般ユーザは自分だけを見られる（戻り先は自分のプロフィール。UserAccess#deny_access）
    def authorize_view
      deny_access("自分のユーザ情報のみ表示できます。") unless manager_or_above? || @user == Current.user
    end

    # メールアドレスの書き換えと利用停止は、管理者・マネージャーだけ
    def require_manager
      deny_access("管理者・マネージャーのみ操作できます。") unless manager_or_above?
    end
end
