import { Controller } from "@hotwired/stimulus"

// 画面を開いたら、いつも一番上から見せる（詳細編集で、どの部品の画面か＝順・ID・名称などが見えるように）。
// ブラウザの「更新」（再読み込み）は、前のスクロール位置を戻すので、下の方（削除ボタンのあたり）が出てしまう。
// その位置の戻しは、読み込みが済むころに行われるので、読み込みの後にもう一度一番上へ送る。
export default class extends Controller {
  connect() {
    this.toTop = () => window.scrollTo(0, 0)
    this.toTop()
    this._frame = requestAnimationFrame(this.toTop)
    if (document.readyState !== "complete") {
      window.addEventListener("load", this.onLoad = () => setTimeout(this.toTop, 0), { once: true })
    }
  }

  disconnect() {
    cancelAnimationFrame(this._frame)
    if (this.onLoad) window.removeEventListener("load", this.onLoad)
  }
}
