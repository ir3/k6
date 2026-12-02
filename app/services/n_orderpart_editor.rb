# frozen_string_literal: true

# 部品番号無or未確定分詳細編集（旧 partsin23.asp）からの1項目の登録
# （旧 partseditD / partseditC / partsreg23 / partsedit23I / partsedit23P / partsedit23K 相当）。
# 画面のフォームは1項目ずつ送るので、1回に1項目だけ受け付ける。
class NOrderpartEditor
  Result = Data.define(:label, :error) do
    def success? = error.nil?
  end

  LABELS = { sno: "順", partsname: "名称", info: "備考", weight: "重量", qty: "数量", mark: "Mark", itemno: "ItemNo",
             unitpd: "単価", rate: "個別掛け率" }.freeze
  # 単価は、値引きなどでマイナスもある
  INTEGER_RANGES = { sno: -99_999..99_999, unitpd: -2_000_000_000..2_000_000_000 }.freeze
  # 数量は、実データに 0.5 などの小数や、マイナスもある。重量・掛け率は 0 以上の小数
  DECIMAL_RANGES = { qty: -999_999.0..999_999.0, weight: 0.0..999_999.0, rate: 0.0..1000.0 }.freeze
  DECIMAL_FORMAT = /\A-?\d+(\.\d+)?\z/
  # 名称の最大長は、部品名だけで仮登録するとき（OrderPartNameAdder）と同じ
  TEXT_MAX_LENGTH = { partsname: OrderPartNameAdder::MAX_LENGTH, info: 100, mark: 10, itemno: 30 }.freeze
  # 空にして消せない項目（名称は、どの部品かを示すので空にできない）
  REQUIRED_TEXT = %i[partsname].freeze

  def initialize(n_orderpart, input)
    @n_orderpart = n_orderpart
    @input = input.to_h.symbolize_keys
  end

  def call
    field = LABELS.keys.find { |key| @input.key?(key) }
    return failure(nil, "登録する項目がありません。") unless field

    label = LABELS.fetch(field)
    return failure(label, "この部品は削除済みです。") unless @n_orderpart.active?

    if INTEGER_RANGES.key?(field)
      save_integer(field, label)
    elsif DECIMAL_RANGES.key?(field)
      save_decimal(field, label)
    else
      save_text(field, label)
    end
  end

  private

  def save_integer(field, label)
    range = INTEGER_RANGES.fetch(field)
    value = IntegerInput.parse(@input[field], range)
    return failure(label, "#{label}は #{range.begin} から #{range.end} の整数で入力してください。") if value.nil?

    field == :unitpd ? @n_orderpart.change_unitpd!(value) : @n_orderpart.update!(field => value)
    success(label)
  end

  def save_decimal(field, label)
    range = DECIMAL_RANGES.fetch(field)
    # 全角で入力されても受け付ける（ASPは英数字入力枠でIME無効化していた）
    raw = @input[field].to_s.unicode_normalize(:nfkc).strip
    unless raw.match?(DECIMAL_FORMAT) && range.cover?(raw.to_f)
      return failure(label, "#{label}は #{format_number(range.begin)} から #{format_number(range.end)} の数で入力してください。")
    end

    field == :qty ? @n_orderpart.change_qty!(raw.to_f) : @n_orderpart.update!(field => raw.to_f)
    success(label)
  end

  def save_text(field, label)
    # 名称は、改行やタブを空白にする（部品名を追加するときと同じ）。ほかも含めて、前後の空白(全角を含む)を除く
    text = @input[field].to_s
    text = text.gsub(/[\r\n\t]+/, " ") if field == :partsname
    text = text.gsub(/\A[[:space:]]+|[[:space:]]+\z/, "")
    # 空にすると消去する。ただし名称は空にできない
    return failure(label, "#{label}を入力してください。") if text.empty? && REQUIRED_TEXT.include?(field)

    max = TEXT_MAX_LENGTH.fetch(field)
    return failure(label, "#{label}は #{max} 文字以内で入力してください。") if text.length > max

    @n_orderpart.update!(field => text.presence)
    success(label)
  end

  def format_number(value)
    value == value.to_i ? value.to_i : value
  end

  def success(label)
    Result.new(label: label, error: nil)
  end

  def failure(label, message)
    Result.new(label: label, error: message)
  end
end
