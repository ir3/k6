class UserProfile < ApplicationRecord
  belongs_to :user
  enum :state, { offline: 0, online: 1, manager: 2, admin: 9 }, validate: true
  # 編集画面の権限の選択肢の説明（値は enum のまま。画面に出ている英語の値に、日本語の説明を添える）
  STATE_LABELS = { "offline" => "利用停止", "online" => "一般", "manager" => "マネージャー", "admin" => "管理者" }.freeze

  # 編集画面の権限の選択肢 [[表示, 値], ...]。打ち込みにすると、大文字・全角・空白などで検証エラーになるので、選択式にする
  def self.state_options
    states.keys.map { |state| [ "#{state}（#{STATE_LABELS.fetch(state, state)}）", state ] }
  end
  validates :firstname, length: { maximum: 20 }
  validates :lastname, length: { maximum: 20 }
  def fullname
    "#{lastname} #{firstname}"
  end

  def role_color_class
    case state
    when "admin"   then "bg-error/20"   # 赤系（管理者）
    when "manager" then "bg-warning/20" # 黄系（マネージャー）
    when "offline" then "bg-base-200"   # グレー系（利用終了）
    end
  end
end
