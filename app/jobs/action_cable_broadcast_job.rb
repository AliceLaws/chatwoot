class ActionCableBroadcastJob < ApplicationJob
  queue_as :critical
  include Events::Types

  CONVERSATION_UPDATE_EVENTS = [
    CONVERSATION_READ,
    CONVERSATION_UPDATED,
    TEAM_CHANGED,
    ASSIGNEE_CHANGED,
    CONVERSATION_STATUS_CHANGED
  ].freeze
  ASSIGNEE_NOTIFICATION_EVENTS = [NOTIFICATION_CREATED, NOTIFICATION_UPDATED, CONVERSATION_MENTIONED].freeze

  def self.enqueue(members, event_name, data, delivery: {})
    widget_members = delivery[:widget_members].to_a.uniq
    client_tokens = delivery[:client_tokens].to_a
    return if members.blank? && widget_members.blank? && client_tokens.blank?

    if delivery[:conversation_id]
      assignment_scope = conversation_delivery_scope(data, delivery[:conversation_id], client_tokens)
    else
      members += client_tokens
    end
    options = widget_options(delivery, widget_members, data)
    options[:assignment_scope] = assignment_scope if assignment_scope
    perform_later(members.uniq, event_name, data, **options)
  end

  def self.conversation_delivery_scope(data, conversation_id, client_tokens)
    scope = { conversation_id: conversation_id, client_tokens: client_tokens }
    alert_meta = data.dig(:notification, :meta)
    scope[:line_mini_app_alert_id] = data.dig(:notification, :id) if alert_meta&.fetch(Notification::LINE_MINI_APP_ALERT_KEY, false)
    scope
  end
  private_class_method :conversation_delivery_scope

  def self.widget_options(delivery, widget_members, data)
    return {} if widget_members.blank?

    { widget_members: widget_members, widget_data: delivery[:widget_data].merge(data.slice(:account_id, :performer)) }
  end
  private_class_method :widget_options

  # Widget sessions get their own payload, or the widget payload of a refreshed conversation.
  def perform(members, event_name, data, **delivery)
    assignment_scope, widget_members, widget_data = delivery.values_at(:assignment_scope, :widget_members, :widget_data)
    if assignment_scope
      conversation = Conversation.find_by(account_id: data[:account_id], id: assignment_scope.fetch(:conversation_id))
      return if conversation.blank?

      members &= scoped_tokens(conversation, event_name, assignment_scope[:line_mini_app_alert_id])
      members |= assignment_scope.fetch(:client_tokens)
    end
    return if members.blank? && widget_members.blank?

    conversation = latest_conversation(event_name, data, conversation)
    broadcast_to_members(members, event_name, conversation ? refreshed_data(conversation, event_name, data) : data)
    broadcast_to_members(widget_members.to_a, event_name, conversation ? refreshed_widget_data(conversation, data) : widget_data)
  end

  private

  def scoped_tokens(conversation, event_name, alert_id)
    if alert_id
      alert = conversation.account.notifications.line_mini_app_alerts.find_by(id: alert_id, primary_actor: conversation)
      return alert&.recipient_can_receive_conversation? ? [alert.user.pubsub_token] : []
    end

    Conversations::AssignedAccess.recipient_tokens(conversation, include_read_only: ASSIGNEE_NOTIFICATION_EVENTS.exclude?(event_name))
  end

  # Ensures that only the latest available data is sent to prevent UI issues
  # caused by out-of-order events during high-traffic periods. This prevents
  # the conversation job from processing outdated data.
  def latest_conversation(event_name, data, conversation)
    return unless CONVERSATION_UPDATE_EVENTS.include?(event_name)

    conversation || Account.find(data[:account_id]).conversations.find_by!(display_id: data[:id])
  end

  def refreshed_data(conversation, event_name, data)
    broadcast_data = conversation.push_event_data.merge(account_id: data[:account_id])
    if event_name == ASSIGNEE_CHANGED
      # Keep the original assignment together even when the conversation is
      # refreshed. The dashboard checks its identity against the current owner.
      # Other events omit this field so unrelated updates cannot overwrite it.
      broadcast_data[:assignment] = {
        automatic: data[:automatic_assignment] == true,
        assignee_id: data.dig(:meta, :assignee, :id),
        assignee_type: data.dig(:meta, :assignee_type),
        updated_at: data[:updated_at]
      }
    end
    broadcast_data
  end

  def refreshed_widget_data(conversation, data)
    conversation.widget_push_event_data.merge(account_id: data[:account_id])
  end

  def broadcast_to_members(members, event_name, broadcast_data)
    members.each do |member|
      ActionCable.server.broadcast(
        member,
        {
          event: event_name,
          data: broadcast_data
        }
      )
    end
  end
end
