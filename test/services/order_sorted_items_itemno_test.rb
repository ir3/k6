# frozen_string_literal: true

require "test_helper"
require "zip"

# ItemNoが「1」「0」(初期値)のときは、どの帳票にも出さない
class OrderSortedItemsItemnoTest < ActiveSupport::TestCase
  setup do
    @order = Order.create!(mno: 202610001, adlist_id: 1, shipname: "第一丸", irate: 1.0)
    Orderpart.create!(mno: @order.mno, sno: 10, partno: "A001", itemno: "1", info: "備考一", qty: 1, unitpd: 100, irate: 1.0, totala: 100)
    Orderpart.create!(mno: @order.mno, sno: 20, partno: "A002", itemno: "0", info: "備考ゼロ", qty: 1, unitpd: 100, irate: 1.0, totala: 100)
    Orderpart.create!(mno: @order.mno, sno: 30, partno: "A003", itemno: "24120-2", info: "備考三", qty: 1, unitpd: 100, irate: 1.0, totala: 100)
  end

  test "printable_itemnoは、1・0・空のときnil、それ以外はそのまま" do
    items = OrderSortedItems.for(@order)
    assert_equal [ nil, nil, "24120-2" ], items.map(&:printable_itemno)
    assert_nil OrderSortedItems::Item.new(itemno: " ").printable_itemno
    assert_nil OrderSortedItems::Item.new(itemno: nil).printable_itemno
    assert_equal "10", OrderSortedItems::Item.new(itemno: "10").printable_itemno
  end

  def strings(report)
    Zip::InputStream.open(report.generate.to_stream) do |io|
      while (entry = io.get_next_entry)
        return io.read.force_encoding("UTF-8").scan(%r{<t[^>]*>([^<]*)</t>}).flatten if entry.name == "xl/worksheets/sheet1.xml"
      end
    end
  end

  {
    "請求書A" => XlsxReports::SeikyuReport,
    "請求書B" => XlsxReports::SeikyuBReport,
    "納品書A" => XlsxReports::NohinReport,
    "出荷案内書" => XlsxReports::ShukkaAnnaiReport,
    "物品受領書" => XlsxReports::JuryoReport,
    "部品荷札" => XlsxReports::NifudaReport,
    "部品見積依頼票" => XlsxReports::MitsumoriIraiReport
  }.each do |label, klass|
    test "#{label}は、ItemNoの1・0を出さず、それ以外は出す" do
      texts = strings(klass.new(@order))
      assert_includes texts, "24120-2"
      assert_not_includes texts, "1"
      assert_not_includes texts, "0"
    end
  end

  test "見積書は、上段の「部品番号 備考 ItemNo」に1・0を付けない" do
    texts = strings(XlsxReports::MitsumoriReport.new(@order))
    assert_includes texts, "A001 備考一"
    assert_includes texts, "A003 備考三 24120-2"
  end
end
