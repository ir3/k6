# frozen_string_literal: true

# 部品使用取引船一覧（旧 partsuselist.asp）。メニューの「部品使用船検索」から開く。
# 部品コードで、その部品を使った取引（取引管理No.と船名）を新しい順に出す。行をクリックすると、その取引の注文部品詳細を開く。
class PartUsesController < ApplicationController
  # GET /part_uses?parts=部品コード
  def index
    @uses = PartUseOrders.new(params[:parts])
    return redirect_to menu_path, alert: "部品コードを入力してください。" if @uses.blank?
    return redirect_to menu_path, alert: "部品コード「#{@uses.code}」の部品も、その部品を使った取引も見つかりません。" if @uses.unknown?

    @part = @uses.part
    @rows = @uses.rows
  end
end
