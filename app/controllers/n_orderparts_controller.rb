# frozen_string_literal: true

# 部品番号無or未確定分詳細編集（旧 partsin23.asp）。注文部品詳細の、部品番号無の明細の「順」から開く。
class NOrderpartsController < ApplicationController
  before_action :set_n_orderpart

  # GET /n_orderparts/1/edit
  def edit
    prepare_edit_screen
  end

  # PATCH /n_orderparts/1
  # 順・名称・備考・重量・数量・Mark・ItemNo・単価・個別掛け率を1項目ずつ登録する
  def update
    result = NOrderpartEditor.new(@n_orderpart, params.fetch(:n_orderpart, {}).permit(*NOrderpartEditor::LABELS.keys)).call

    if result.success?
      # 登録したら注文部品詳細に戻る（旧 partsin23.asp と同じ）。どの部品か分かるように名称を添える
      # 注文部品詳細では、登録した行のところまで送る（redirect_to_order が ?row= に行の id を付ける）
      redirect_to_order "部品「#{@n_orderpart.partsname}」の#{result.label}を登録しました。"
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

    redirect_to_order "部品「#{@n_orderpart.partsname}」を削除しました。"
  end

  private

  # 注文部品詳細の、この行のところに戻る（注文が見つからなければ取引一覧）。
  # 削除した行も取り消し線で残るので、削除でもその行まで送る（?row= に行の id）。
  # 更新・削除(POST+_method)のリダイレクトは 303 にする（Turbo/fetch が元のメソッドのまま追従しないように）
  def redirect_to_order(notice)
    order = Order.find_by(mno: @n_orderpart.mno)
    redirect_to (order ? order_path(order, row: helpers.dom_id(@n_orderpart)) : orders_path),
                status: :see_other, notice: notice
  end

  def set_n_orderpart
    @n_orderpart = NOrderpart.find(params.expect(:id))
  end

  def prepare_edit_screen
    @order = Order.find_by(mno: @n_orderpart.mno)
  end
end
