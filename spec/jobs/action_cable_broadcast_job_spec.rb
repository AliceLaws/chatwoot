require 'rails_helper'

RSpec.describe ActionCableBroadcastJob do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:stale_data) { { id: conversation.display_id, account_id: account.id, status: 'open' } }

  before do
    conversation.update!(status: :resolved)
    allow(ActionCable.server).to receive(:broadcast)
  end

  it 'refreshes a conversation event with the full payload for agents and the widget payload for widget sessions' do
    described_class.perform_now(['agent-token'], Events::Types::CONVERSATION_STATUS_CHANGED, stale_data,
                                widget_members: ['widget-token'], widget_data: stale_data)

    expect(ActionCable.server).to have_received(:broadcast).with(
      'agent-token',
      { event: Events::Types::CONVERSATION_STATUS_CHANGED, data: conversation.reload.push_event_data.merge(account_id: account.id) }
    )
    expect(ActionCable.server).to have_received(:broadcast).with(
      'widget-token',
      { event: Events::Types::CONVERSATION_STATUS_CHANGED, data: conversation.reload.widget_push_event_data.merge(account_id: account.id) }
    )
  end

  it 'sends the prebuilt payloads for events that are not refreshed' do
    widget_data = { id: 1, account_id: account.id }
    described_class.perform_now(['agent-token'], Events::Types::MESSAGE_CREATED, { id: 1, content: 'hi', account_id: account.id },
                                widget_members: ['widget-token'], widget_data: widget_data)

    expect(ActionCable.server).to have_received(:broadcast).with(
      'agent-token', { event: Events::Types::MESSAGE_CREATED, data: { id: 1, content: 'hi', account_id: account.id } }
    )
    expect(ActionCable.server).to have_received(:broadcast).with(
      'widget-token', { event: Events::Types::MESSAGE_CREATED, data: widget_data }
    )
  end

  it 'sends widget sessions their payload when there are no agent members' do
    described_class.perform_now([], Events::Types::CONVERSATION_STATUS_CHANGED, stale_data,
                                widget_members: ['widget-token'], widget_data: stale_data)

    expect(ActionCable.server).to have_received(:broadcast).once.with(
      'widget-token',
      { event: Events::Types::CONVERSATION_STATUS_CHANGED, data: conversation.reload.widget_push_event_data.merge(account_id: account.id) }
    )
  end

  it 'drops a queued agent payload after reassignment while preserving customer and administrator delivery' do
    old_owner = create(:user, account: account)
    new_owner = create(:user, account: account)
    admin = create(:user, account: account, role: :administrator)
    create(:inbox_member, inbox: conversation.inbox, user: old_owner)
    create(:inbox_member, inbox: conversation.inbox, user: new_owner)
    conversation.update!(assignee: old_owner)
    queued_recipients = [old_owner.pubsub_token, admin.pubsub_token]
    conversation.update!(assignee: new_owner)

    event = Events::Types::MESSAGE_CREATED
    data = { id: 1, content: 'New message', account_id: account.id }
    scope = { conversation_id: conversation.id, client_tokens: ['client-token'] }
    described_class.perform_now(queued_recipients, event, data, assignment_scope: scope)

    expect(ActionCable.server).not_to have_received(:broadcast).with(old_owner.pubsub_token, anything)
    expect(ActionCable.server).to have_received(:broadcast).with(admin.pubsub_token, { event: event, data: data })
    expect(ActionCable.server).to have_received(:broadcast).with('client-token', { event: event, data: data })
  end

  it 'delivers team messages to supervisors without including them in assignee notifications' do
    team = create(:team, account: account)
    supervisor = create(:user, account: account)
    create(:team_member, team: team, user: supervisor, role: :supervisor)
    create(:inbox_member, inbox: conversation.inbox, user: supervisor)
    conversation.update!(team: team)
    data = { id: 1, account_id: account.id }
    scope = { conversation_id: conversation.id, client_tokens: [] }
    recipients = [supervisor.pubsub_token]

    message_event = Events::Types::MESSAGE_CREATED
    notification_event = Events::Types::NOTIFICATION_CREATED
    described_class.perform_now(recipients, message_event, data, assignment_scope: scope)
    described_class.perform_now(recipients, notification_event, data, assignment_scope: scope)

    expect(ActionCable.server).to have_received(:broadcast).with(supervisor.pubsub_token, { event: message_event, data: data })
    expect(ActionCable.server).not_to have_received(:broadcast).with(supervisor.pubsub_token, { event: notification_event, data: data })
  end

  it 'checks the supervisor still has access before delivering a queued LINE MINI App alert' do
    skip 'LINE MINI App alerts depend on CE assigned conversation access' if ChatwootApp.enterprise?

    account.enable_features!('assigned_conversation_access')
    team = create(:team, account: account)
    supervisor = create(:user, account: account)
    membership = create(:team_member, team: team, user: supervisor, role: :supervisor)
    create(:inbox_member, inbox: conversation.inbox, user: supervisor)
    conversation.update!(team: team)
    alert = create(:notification, account: account, primary_actor: conversation, user: supervisor, notification_type: :conversation_mention,
                                  meta: { Notification::LINE_MINI_APP_ALERT_KEY => true })
    data = { account_id: account.id, notification: alert.push_event_data }
    scope = { conversation_id: conversation.id, client_tokens: [], line_mini_app_alert_id: alert.id }
    event = Events::Types::NOTIFICATION_CREATED
    recipients = [supervisor.pubsub_token]

    described_class.perform_now(recipients, event, data, assignment_scope: scope)
    membership.member!
    described_class.perform_now(recipients, event, data, assignment_scope: scope)

    expect(ActionCable.server).to have_received(:broadcast).with(supervisor.pubsub_token, { event: event, data: data }).once
  end
end
