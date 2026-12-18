class Line::MiniAppScanAlert
  pattr_initialize [:conversation!, :scan_id!, :repeated!, :assigned_from_waiting, :scanned_assignee_id, :scanned_team_id]

  def self.recorded?(conversation, scan_id)
    conversation.messages.exists?(private: true, additional_attributes: { 'line_mini_app_scan_id' => scan_id })
  end

  def perform
    return if self.class.recorded?(conversation, scan_id)

    note = conversation.messages.create!(
      account: conversation.account, inbox: conversation.inbox, sender: Current.user,
      message_type: :activity, private: true, content: alert_message,
      additional_attributes: { 'line_mini_app_scan_id' => scan_id }
    )
    recipients.each do |recipient|
      recipient.notifications.create!(
        account: conversation.account, primary_actor: conversation, secondary_actor: note,
        notification_type: :conversation_mention, meta: { Notification::LINE_MINI_APP_ALERT_KEY => true }
      )
    end
  end

  private

  def alert_message
    customer = label(conversation.contact.name).presence || I18n.t('notifications.line_mini_app.customer')
    return repeat_message(customer) if repeated && !assigned_from_waiting

    context = { customer: customer, team: label(conversation.team&.display_name), adviser: label(conversation.assignee&.name) }
    I18n.t("notifications.line_mini_app.#{join_message_key}", **context)
  end

  def repeat_message(customer)
    owner = label(conversation.assignee&.name).presence
    current = owner || I18n.t('notifications.line_mini_app.unassigned')
    key = owner ? 'repeat_scan' : 'repeat_waiting'
    I18n.t("notifications.line_mini_app.#{key}", customer: customer,
                                                 current: with_team(current, conversation.team), scanned: scanned_target)
  end

  def scanned_target
    account = conversation.account
    team = account.teams.find_by(id: scanned_team_id) if scanned_team_id.present?
    if scanned_assignee_id.present?
      person = account.users.find_by(id: scanned_assignee_id)
      name = label(person&.name).presence || I18n.t('notifications.line_mini_app.unknown_person')
      return with_team(name, team)
    end

    return I18n.t('notifications.line_mini_app.team_code', team: label(team.display_name)) if team

    I18n.t('notifications.line_mini_app.unknown_target')
  end

  def with_team(name, team)
    team ? "#{name}（#{label(team.display_name)}）" : name
  end

  def join_message_key
    return :assigned_from_waiting if assigned_from_waiting

    if conversation.assignee
      return conversation.team ? :assigned_to_team : :assigned_without_team
    end

    conversation.team ? :awaiting_team : :awaiting_admin
  end

  def label(name)
    # Display names may be supplied by LINE users; they must stay plain text in the note.
    name.to_s.gsub(/[[:cntrl:]\[\]()<>]/, ' ').squish.truncate(80)
  end

  def recipients
    account = conversation.account
    supervisors = account.agents.where(id: TeamMember.supervisor.where(team_id: conversation.team_id).select(:user_id))
                         .where(id: conversation.inbox.inbox_members.select(:user_id))
    account.administrators.or(supervisors).where.not(confirmed_at: nil)
  end
end
