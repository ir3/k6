# frozen_string_literal: true

require "test_helper"
require "zip"

# 部品荷札(excel/明陽丸-ドックエフ.xlsを参考にした荷札)のテスト
class NifudaReportTest < ActiveSupport::TestCase
  setup do
    @order = Order.create!(mno: 202610001, adlist_id: 1, shipname: "第一丸", irate: 1.0)
    Orderpart.create!(mno: @order.mno, sno: 10, partno: "A001", itemno: "24120-2", info: "備考A", qty: 12, unitpd: 100, irate: 1.0, totala: 1200)
    Orderpart.create!(mno: @order.mno, sno: 20, partno: "A002", itemno: "1", qty: 0, unitpd: 100, irate: 1.0, totala: 0)
    Orderpart.create!(mno: @order.mno, sno: 30, partno: "A003", itemno: "1", unit: "10", qty: 2, unitpd: 100, irate: 1.0, totala: 200)
    NOrderpart.create!(mno: @order.mno, sno: 40, partsname: "部品番号なし", qty: 1, unitpd: 100, rate: 1.0, totala: 100, tvalid: 1)
    NOrderpart.create!(mno: @order.mno, sno: 41, partsname: "数量なし", qty: 0, unitpd: 100, rate: 1.0, totala: 0, tvalid: 1)
  end

  def sheet_xml(report)
    Zip::InputStream.open(report.generate.to_stream) do |io|
      while (entry = io.get_next_entry)
        return io.read.force_encoding("UTF-8") if entry.name == "xl/worksheets/sheet1.xml"
      end
    end
  end

  def cell(xml, ref)
    xml[/<c r="#{ref}"[^>]*>(?:<is><t[^>]*>([^<]*)<\/t><\/is>|<v>([^<]*)<\/v>)/, 1] || xml[/<c r="#{ref}"[^>]*><v>([^<]*)<\/v>/, 1]
  end

  test "札は部品1点につき2行で、数量0の明細は出さず、部品番号の無い明細も数量があれば出し、最後に船名の札が付く" do
    xml = sheet_xml(XlsxReports::NifudaReport.new(@order))
    # 札3枚(A001・A003・部品番号なし)+船名の札 = 8行
    assert_equal 8, xml.scan(/<row /).size
    assert_includes [ nil, "" ], cell(xml, "A6"), "部品番号の無い明細は、部品コードが空欄"
    assert_equal [ "部品番号なし", "1" ], [ cell(xml, "B6"), cell(xml, "C6") ]
    assert_equal [ "24120-2", "A001" ], [ cell(xml, "A1"), cell(xml, "A2") ]
    assert_equal " 備考A", cell(xml, "B1")
    assert_equal "12", cell(xml, "C2")
    assert_equal "A003", cell(xml, "A4")
    assert_nil cell(xml, "A3"), "ItemNoの初期値(1)は出さない"
    assert_equal " (10S)", cell(xml, "C3"), "販売単位が数字のときは数量の上に (10S)"
    assert_equal "第一丸", cell(xml, "B7")
    assert_includes xml, "<mergeCell ref='B7:B8'"
  end

  test "販売単位の数字は、10固定ではなくその数字を (数字S) の形で出す" do
    Orderpart.create!(mno: @order.mno, sno: 70, partno: "A006", unit: "6", qty: 3, unitpd: 100, irate: 1.0, totala: 300)
    Orderpart.create!(mno: @order.mno, sno: 80, partno: "A007", unit: "12", qty: 1, unitpd: 100, irate: 1.0, totala: 100)
    Orderpart.create!(mno: @order.mno, sno: 90, partno: "A008", unit: "SET", qty: 1, unitpd: 100, irate: 1.0, totala: 100)
    xml = sheet_xml(XlsxReports::NifudaReport.new(@order))
    units = (1..xml.scan(/<row /).size).step(2).to_h { |r| [ cell(xml, "A#{r + 1}"), cell(xml, "C#{r}") ] }
    assert_equal " (10S)", units["A003"]
    assert_equal " (6S)", units["A006"]
    assert_equal " (12S)", units["A007"]
    assert_nil units["A008"], "文字の販売単位は出さない"
  end

  test "札5枚ごとに改ページし、A4縦・余白0・倍率150%にする" do
    xml = sheet_xml(XlsxReports::NifudaReport.new(@order))
    assert_includes xml, 'orientation="portrait"'
    assert_includes xml, 'scale="150"'
    assert_includes xml, 'left="0"'
    Orderpart.create!(mno: @order.mno, sno: 50, partno: "A005", qty: 1, unitpd: 100, irate: 1.0, totala: 100)
    5.times { |i| Orderpart.create!(mno: @order.mno, sno: 60 + i, partno: "B00#{i}", qty: 1, unitpd: 100, irate: 1.0, totala: 100) }
    xml = sheet_xml(XlsxReports::NifudaReport.new(@order))
    # 札: A001・A003・部品番号なし・A005・B000〜B004・船名 = 10枚 → 5枚目の後(10行目と11行目の間)で改ページ
    assert_equal [ "10" ], xml.scan(/<brk id="(\d+)"/).flatten
  end

  test "船名の札の文字は、長い船名では小さくなる" do
    assert_equal 72, XlsxReports::NifudaReport.new(@order).send(:ship_name_size)
    @order.update!(shipname: "ＮＩＰＰＯＮ　ＭＡＲＵ　ＴＥＳＴ　ＳＨＩＰ")
    assert_operator XlsxReports::NifudaReport.new(@order).send(:ship_name_size), :<, 72
  end
end
