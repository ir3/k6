import { Controller } from "@hotwired/stimulus"

// 詳細編集で登録したあと、注文部品詳細の、その行のところまで送る（スクロールする）。
// 行の id は ?row= で渡す（例: orderpart_123, n_orderpart_456）。
// URL のアンカー(#)は、Turbo がフォーム送信後のリダイレクトで落とすので使えない。
// 行が固定表示の項目名の下に隠れないのは、sticky-offset が html に入れる scroll-padding-top による。
export default class extends Controller {
  static values = { id: String }

  connect() {
    // Turbo の画面の切り替え（先頭へのスクロール）と、sticky-offset の高さの計算が済んでから送る
    this._frame = requestAnimationFrame(() => {
      this._frame = requestAnimationFrame(() => {
        document.getElementById(this.idValue)?.scrollIntoView({ block: "start" })
      })
    })
  }

  disconnect() {
    cancelAnimationFrame(this._frame)
  }
}
