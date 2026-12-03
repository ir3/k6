require "test_helper"
require "zip"

# 部品見積依頼票の単価は、桁が多くても枠に入るように「縮小して全体を表示する」にする
class MitsumoriIraiReportTest < ActiveSupport::TestCase
  setup do
    @order = Order.create!(mno: 202610001, adlist_id: 1, shipname: "第一丸", irate: 1.0)
    Orderpart.create!(mno: @order.mno, sno: 10, partno: "P-1", qty: 1, unitpd: 7_045_000, irate: 1.2, totala: 7_045_000)
  end

  def entries
    result = {}
    Zip::InputStream.open(XlsxReports::MitsumoriIraiReport.new(@order).generate.to_stream) do |io|
      while (entry = io.get_next_entry)
        result[entry.name] = io.read.force_encoding("UTF-8")
      end
    end
    result
  end

  test "旧単価・新単価のセルは、縮小して全体を表示する" do
    files = entries
    styles = Nokogiri::XML(files.fetch("xl/styles.xml")).remove_namespaces!.xpath("//cellXfs/xf")
    sheet = Nokogiri::XML(files.fetch("xl/worksheets/sheet1.xml")).remove_namespaces!

    [ "7045000", "8450000" ].each do |price|
      cell = sheet.xpath("//c[v='#{price}']").first
      assert cell, "単価 #{price} のセルが無い"
      alignment = styles[cell["s"].to_i].at_xpath("alignment")
      assert_equal "1", alignment["shrinkToFit"]
    end
  end
end
