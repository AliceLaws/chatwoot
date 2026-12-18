class Line::KiaWelcome
  pattr_initialize [:conversation!, :customer]

  def content
    greeting = "#{customer.to_s.squish}您好！\n感謝您加入 KIA 嘉樂寶汽車官方帳號 😊"
    [greeting, "#{introduction}\n#{invitation}", description].compact.join("\n\n")
  end

  private

  def team_name
    conversation.team&.display_name
  end

  def adviser
    conversation.assignee&.name.to_s.squish.presence
  end

  def service_center?
    team_name&.end_with?('服務廠')
  end

  def introduction
    return pending_introduction unless adviser
    return "我是您的專屬業務 #{adviser}。" unless team_name

    role = service_center? ? '服務專員' : '業務顧問'
    "我是 #{team_name} 的#{role} #{adviser}，很高興為您服務！"
  end

  def pending_introduction
    team_name ? "將由 #{team_name} 安排專人為您服務。" : '我們會安排專人為您服務。'
  end

  def invitation
    return '歡迎直接在這裡留言，告訴我們您的需求。' unless adviser
    return '如果您想預約保養、維修或詢問車況，歡迎直接在這裡留言給我。' if service_center?

    '如果您想了解車款、預約試乘或有任何購車問題，歡迎直接在這裡留言給我。'
  end

  def description
    # The team editor is a single-line input. Accept literal backslash-n and actual line breaks.
    conversation.team&.description.to_s.gsub(/\\n|\r\n?/, "\n").strip.presence
  end
end
