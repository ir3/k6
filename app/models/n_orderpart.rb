# frozen_string_literal: true

# 部品番号無（部品番号が無い・未確定の部品）の明細（旧 部品番号無 テーブル）。tvalid=1 が有効、0 が削除済み
class NOrderpart < ActiveRecord::Base
  # 有効な行か（削除済みは tvalid=0。注文部品詳細では取り消し線で出す）
  def active?
    tvalid.to_i == 1
  end

  # 数量を変える（旧 partsreg23.asp）。合計金額(totala)は 単価×数量 で取り直す。重量は数量に連動しない（重量入力で別に入れる）
  def change_qty!(new_qty)
    update!(qty: new_qty, totala: (unitpd.to_i * new_qty).round)
  end

  # 単価を変える（旧 partsedit23P.asp）。合計金額(totala)は 単価×数量 で取り直す
  def change_unitpd!(new_price)
    update!(unitpd: new_price, totala: (new_price * qty.to_f).round)
  end

  # この部品を削除する（旧 partsdel3.asp）。旧ASPと同じく、行は消さずに無効(tvalid=0)にする
  def discard!
    update!(tvalid: 0)
  end
end
