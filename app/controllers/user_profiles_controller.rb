class UserProfilesController < ApplicationController
  include UserAccess

  before_action :set_user_profile, only: %i[ show edit update destroy ]
  before_action :require_admin, only: %i[ index destroy ]
  before_action :authorize_edit, only: %i[ edit update ]
  before_action :authorize_view, only: %i[ show ]

  # GET /user_profiles (管理者のみ)
  def index
    @user_profiles = UserProfile.includes(:user)
  end

  # GET /user_profiles/1（1 はプロフィールの id。ユーザの id ではない）(管理者・マネージャー or 自分のプロフィールのみ)
  def show
  end

  # GET /user_profiles/new
  def new
    @user_profile = UserProfile.new
  end

  # GET /user_profiles/1/edit (管理者 or 自分のプロフィールのみ)
  def edit
  end

  # POST /user_profiles
  def create
    @user_profile = UserProfile.new(user_profile_params)

    respond_to do |format|
      if @user_profile.save
        format.html { redirect_to @user_profile, notice: "User profile was successfully created." }
        format.json { render :show, status: :created, location: @user_profile }
      else
        format.html { render :new, status: :unprocessable_entity }
        format.json { render json: @user_profile.errors, status: :unprocessable_entity }
      end
    end
  end

  # PATCH/PUT /user_profiles/1 (管理者 or 自分のプロフィールのみ)
  def update
    respond_to do |format|
      if @user_profile.update(user_profile_params)
        format.html { redirect_to @user_profile, notice: "プロフィールを更新しました。", status: :see_other }
        format.json { render :show, status: :ok, location: @user_profile }
      else
        format.html { render :edit, status: :unprocessable_entity }
        format.json { render json: @user_profile.errors, status: :unprocessable_entity }
      end
    end
  end

  # DELETE /user_profiles/1 (管理者のみ)
  def destroy
    @user_profile.destroy!

    respond_to do |format|
      format.html { redirect_to user_profiles_path, notice: "User profile was successfully destroyed.", status: :see_other }
      format.json { head :no_content }
    end
  end

  private

    # 画面の id はプロフィールの id にそろえる（以前は show / edit だけユーザの id で探していて、2つの id がずれると別の人の画面になった）。
    # @user は、更新に失敗して編集画面を出し直すときにも要るので、ここで入れる（入れていないと 500 エラーになっていた）
    def set_user_profile
      @user_profile = UserProfile.find(params.expect(:id))
      @user = @user_profile.user
    end

    # 管理者のみ許可（戻り先は自分のプロフィール。UserAccess#deny_access）
    def require_admin
      deny_access("管理者のみアクセスできます。") unless admin?
    end

    # 管理者 or 自分のプロフィールのみ編集可能
    def authorize_edit
      deny_access("自分のプロフィールのみ編集できます。") unless admin? || own_profile?
    end

    # 管理者・マネージャーは全員のプロフィールを、一般ユーザは自分のプロフィールだけを見られる
    def authorize_view
      deny_access("自分のプロフィールのみ表示できます。") unless manager_or_above? || own_profile?
    end

    def own_profile?
      @user_profile.user_id == Current.user.id
    end

    # 管理者はstate含む全項目、一般ユーザは姓名のみ変更可能
    def user_profile_params
      if admin?
        params.fetch(:user_profile, {}).permit(:lastname, :firstname, :state)
      else
        params.fetch(:user_profile, {}).permit(:lastname, :firstname)
      end
    end
end
