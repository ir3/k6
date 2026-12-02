# frozen_string_literal: true

require "test_helper"
require "zip"

# 品番・ItemNo(数字だけの値や、先頭が0の値)が、数値にならず文字列のまま(左寄せ・先頭の0を残して)出ること
class PartNumberCellsTest < ActiveSupport::TestCase
  setup do
    @order = Order.create!(mno: 202610001, adlist_id: 1, shipname: "第一丸", irate: 1.0)
    Orderpart.create!(mno: @order.mno, sno: 10, partno: "0012345", itemno: "89054", qty: 2, unitpd: 100, irate: 1.0, totala: 200)
  end

  def sheet_xml(report)
    Zip::InputStream.open(report.generate.to_stream) do |io|
      while (entry = io.get_next_entry)
        return io.read.force_encoding("UTF-8") if entry.name == "xl/worksheets/sheet1.xml"
      end
    end
  end

  # セルが文字列として書かれているか(数値なら<v>だけ、文字列ならinlineStr)。値も返す
  def string_cell?(xml, value)
    xml.match?(%r{<c r="[A-Z]+\d+"[^>]*t="inlineStr"[^>]*><is><t[^>]*>#{Regexp.escape(value)}</t></is></c>}) ||
      xml.match?(%r{<c r="[A-Z]+\d+"[^>]*><is><t[^>]*>#{Regexp.escape(value)}</t></is></c>})
  end

  {
    "請求書A" => XlsxReports::SeikyuReport,
    "出荷案内書" => XlsxReports::ShukkaAnnaiReport,
    "物品受領書" => XlsxReports::JuryoReport,
    "部品荷札" => XlsxReports::NifudaReport
  }.each do |label, klass|
    test "#{label}は、数字だけの部品番号・ItemNoを文字列で書き、先頭の0を消さない" do
      xml = sheet_xml(klass.new(@order))
      assert string_cell?(xml, "0012345"), "部品番号の先頭の0が消えている、または文字列でない"
      assert string_cell?(xml, "89054"), "ItemNoが文字列でない"
    end
  end

  test "見積書は、上段の「部品番号 備考 ItemNo」を文字列で書く" do
    xml = sheet_xml(XlsxReports::MitsumoriNoPartReport.new(@order))
    # 部品番号なし見積は上段にItemNoだけが出る(数字だけ)
    assert string_cell?(xml, "89054")
  end
end
