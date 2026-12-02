require "test_helper"
require Rails.root.join("db/import/duplicate_orderparts").to_s

# 部品明細の重複を見つける処理（db/import/duplicate_orderparts.rb）
class DuplicateOrderpartsTest < ActiveSupport::TestCase
  setup do
    @a = Orderpart.create!(mno: 202612001, sno: 10, partno: "F6904501A", qty: 6)
    @io = StringIO.new
  end

  def run_report(**options)
    DuplicateOrderparts.call(io: @io, **options)
  end

  test "nothing is reported when no row is duplicated" do
    assert_empty run_report
    assert_match(/重複はありません/, @io.string)
  end

  test "the same part with the same order in one deal is reported with the ids" do
    b = Orderpart.create!(mno: 202612001, sno: 10, partno: "F6904501A", qty: 6)
    found = run_report
    assert_equal [ { mno: 202612001, partno: "F6904501A", sno: 10, ids: [ @a.id, b.id ].sort } ], found
    assert_match(/取引=202612001 部品=F6904501A 順=10 id=#{@a.id},#{b.id}/, @io.string)
    assert_match(/1 件（1 取引）/, @io.string)
  end

  test "a different order number, a different deal or a different part is not a duplicate" do
    Orderpart.create!(mno: 202612001, sno: 20, partno: "F6904501A", qty: 1)
    Orderpart.create!(mno: 202612002, sno: 10, partno: "F6904501A", qty: 1)
    Orderpart.create!(mno: 202612001, sno: 10, partno: "A002", qty: 1)
    assert_empty run_report
  end

  test "deleted rows and rows without a part number are not counted" do
    Orderpart.create!(mno: 202612001, sno: 10, partno: "F6904501A", qty: 6, deleted_at: Time.current)
    Orderpart.create!(mno: 202612001, sno: 30, partno: "", qty: 1)
    Orderpart.create!(mno: 202612001, sno: 30, partno: "", qty: 1)
    assert_empty run_report
  end

  test "the list is cut at the limit and says how many are left" do
    3.times do |i|
      2.times { Orderpart.create!(mno: 202612010 + i, sno: 10, partno: "P#{i}", qty: 1) }
    end
    run_report(limit: 2)
    assert_match(/3 件（3 取引）/, @io.string)
    assert_match(/ほか 1 件/, @io.string)
    assert_equal 2, @io.string.scan(/^  取引=/).size
  end
end

# 取り込みのあと、k6 で二重に入れた行を消す処理（supersede）
class DuplicateOrderpartsSupersedeTest < ActiveSupport::TestCase
  setup do
    # k6 で入れた行（ID 100、101）。Access は同じ明細を、別の ID（200、201）で持っている
    @k6a = Orderpart.create!(id: 100, mno: 202612001, sno: 10, partno: "F6904501A", qty: 6)
    @k6b = Orderpart.create!(id: 101, mno: 202612001, sno: 20, partno: "977843410", qty: 1)
    @io = StringIO.new
  end

  def access_row(id, mno: 202612001, partno: "F6904501A", sno: 10, kzaiko: nil)
    { id: id, mno: mno.to_s, partno: partno, sno: sno&.to_s, kzaiko: kzaiko }
  end

  def supersede(rows, **options)
    DuplicateOrderparts.supersede(rows, io: @io, **options)
  end

  test "a k6 row with the same deal, part and order as an Access row under another id is deleted logically" do
    Orderpart.create!(id: 200, mno: 202612001, sno: 10, partno: "F6904501A", qty: 6)
    result = supersede([ access_row(200) ])
    assert_equal [ 100 ], result.map(&:id)
    assert_not_nil Orderpart.unscoped.find(100).deleted_at
    assert_nil Orderpart.unscoped.find(200).deleted_at
    assert_nil Orderpart.unscoped.find(101).deleted_at # 別の部品の行は残る
    assert_match(/対象 id=100 取引=202612001 部品=F6904501A 順=10 数量=6/, @io.string)
    assert_match(/1 件、論理削除しました/, @io.string)
  end

  test "the row of Access itself is never deleted, even when Access has the same part twice" do
    Orderpart.create!(id: 200, mno: 202612001, sno: 10, partno: "F6904501A", qty: 6)
    Orderpart.create!(id: 201, mno: 202612001, sno: 10, partno: "F6904501A", qty: 6)
    result = supersede([ access_row(200), access_row(201) ])
    assert_equal [ 100 ], result.map(&:id) # k6 の行だけ
    assert_nil Orderpart.unscoped.find(200).deleted_at
    assert_nil Orderpart.unscoped.find(201).deleted_at
  end

  test "a k6 row that Access does not have is kept" do
    result = supersede([ access_row(200, partno: "A999", sno: 10) ])
    assert_empty result
    assert_nil Orderpart.unscoped.find(100).deleted_at
    assert_match(/Access に無い ID で重複している明細はありません/, @io.string)
  end

  test "a row of another deal, another order number or the stock mark is not the same row" do
    rows = [ access_row(200, mno: 202612002), access_row(201, sno: 30), access_row(202, kzaiko: "^") ]
    assert_empty supersede(rows)
  end

  test "the part number ignores the case and the spaces, and an empty part number is not compared" do
    Orderpart.create!(id: 102, mno: 202612001, sno: 40, partno: "", qty: 1)
    rows = [ access_row(200, partno: " f6904501a "), access_row(201, partno: "", sno: 40) ]
    assert_equal [ 100 ], supersede(rows).map(&:id)
  end

  test "an order number that is empty in Access matches an empty one in k6" do
    Orderpart.create!(id: 103, mno: 202612001, sno: nil, partno: "B1", qty: 1)
    assert_equal [ 103 ], supersede([ access_row(200, partno: "B1", sno: nil) ]).map(&:id)
  end

  test "rows that are already deleted are not listed again" do
    Orderpart.unscoped.where(id: 100).update_all(deleted_at: Time.current)
    assert_empty supersede([ access_row(200) ])
  end

  test "dry run lists the rows but changes nothing" do
    result = supersede([ access_row(200) ], dry_run: true)
    assert_equal [ 100 ], result.map(&:id)
    assert_nil Orderpart.unscoped.find(100).deleted_at
    assert_match(/DRY_RUN のため、1 件は削除しません/, @io.string)
  end

  test "more rows than the limit stops without deleting anything" do
    rows = [ access_row(200), access_row(201, partno: "977843410", sno: 20) ]
    error = assert_raises(DuplicateOrderparts::TooMany) { supersede(rows, max_delete: 1) }
    assert_match(/2 件あり、上限 1 件/, error.message)
    assert_nil Orderpart.unscoped.find(100).deleted_at
    assert_nil Orderpart.unscoped.find(101).deleted_at
    assert_equal 2, @io.string.scan(/^  対象/).size # 消さなくても、対象は表示する
  end
end
