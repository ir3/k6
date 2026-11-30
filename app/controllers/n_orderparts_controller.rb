# frozen_string_literal: true

# 部品番号無or未確定分詳細編集（旧 partsin23.asp）。注文部品詳細の、部品番号無の明細の「順」から開く。
class NOrderpartsController < ApplicationController
  before_action :set_n_orderpart

  # GET /n_orderparts/1/edit
  def edit
    prepare_edit_screen
  end

  # PATCH /n_orderparts/1
  # 順・備考・重量・数量・Mark・ItemNo・単価・個別掛け率を1項目ずつ登録する
  def update
    result = NOrderpartEditor.new(@n_orderpart, params.fetch(:n_orderpart, {}).permit(*NOrderpartEditor::LABELS.keys)).call

    if result.success?
      # 更新(POST+_method)のリダイレクトは 303 にする（Turbo/fetch が元のメソッドのまま追従しないように）
      redirect_to edit_n_orderpart_path(@n_orderpart), status: :see_other, notice: "#{result.label}を登録しました。"
    else
      @n_orderpart.reload
      prepare_edit_screen
      flash.now[:alert] = result.error
      render :edit, status: :unprocessable_entity
    end
  end

  # DELETE /n_orderparts/1
  # 「この部品を削除する」（旧 partsdel3.asp）。旧ASPと同じく、行は消さずに無効にして、注文部品詳細に戻る
  def destroy
    @n_orderpart.discard!
    order = Order.find_by(mno: @n_orderpart.mno)

    redirect_to(order ? order_path(order) : orders_path, status: :see_other,
                notice: "部品「#{@n_orderpart.partsname}」を削除しました。")
  end

  private

  def set_n_orderpart
    @n_orderpart = NOrderpart.find(params.expect(:id))
  end

  def prepare_edit_screen
    @order = Order.find_by(mno: @n_orderpart.mno)
  end
end
