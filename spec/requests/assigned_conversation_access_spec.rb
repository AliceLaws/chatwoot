require 'rails_helper'

RSpec.describe 'Assigned conversation access', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, enable_auto_assignment: false) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account) }
  let(:other_agent) { create(:user, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent) }
  let(:agent_headers) { { api_access_token: agent.access_token.token } }
  let(:other_headers) { { api_access_token: other_agent.access_token.token } }
  let(:admin_headers) { { api_access_token: admin.access_token.token } }
  let(:api_path) { "/api/v1/accounts/#{account.id}" }
  let(:conversation_path) { "#{api_path}/conversations/#{conversation.display_id}" }

  before do
    skip 'Assigned conversation access is a Community Edition setting' if ChatwootApp.enterprise?

    account.enable_features!('assigned_conversation_access')
    create(:inbox_member, inbox: inbox, user: agent)
    create(:inbox_member, inbox: inbox, user: other_agent)
  end

  it 'scopes lists and message search even when both agents belong to the only inbox' do
    other_conversation = create(:conversation, account: account, inbox: inbox, assignee: other_agent)
    own_message = create(:message, account: account, inbox: inbox, conversation: conversation, content: 'Test greeting to first customer')
    create(:message, account: account, inbox: inbox, conversation: other_conversation, content: 'Test greeting to second customer')

    get "#{api_path}/conversations", headers: agent_headers, params: { inbox_id: inbox.id, assignee_type: 'all' }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('data', 'payload').pluck('id')).to contain_exactly(conversation.display_id)

    get "#{api_path}/search/messages", headers: agent_headers, params: { q: 'greeting' }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('payload', 'messages').pluck('id')).to contain_exactly(own_message.id)
  end

  it 'retains read access while transferring reply and notification access on reassignment' do
    notification = create(:notification, account: account, user: agent, primary_actor: conversation)

    get "#{conversation_path}/messages", headers: agent_headers
    expect(response).to have_http_status(:ok)

    post "#{conversation_path}/assignments", headers: admin_headers, params: { assignee_id: other_agent.id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(notification.reload).not_to be_recipient_can_receive_conversation

    get "#{conversation_path}/messages", headers: agent_headers
    expect(response).to have_http_status(:ok)
    post "#{conversation_path}/messages", headers: agent_headers, params: { content: 'Old owner reply', message_type: 'outgoing' }, as: :json
    expect(response).to have_http_status(:unauthorized)

    post "#{conversation_path}/messages", headers: other_headers, params: { content: 'New owner reply', message_type: 'outgoing' }, as: :json
    expect(response).to have_http_status(:ok)
    expect(conversation.messages.outgoing.pluck(:content)).to contain_exactly('New owner reply')
  end

  it 'retains read access when routing changes the team before assigning the new agent' do
    original_team = create(:team, account: account, allow_auto_assign: false)
    destination_team = create(:team, account: account, allow_auto_assign: false)
    create(:team_member, team: original_team, user: agent)
    create(:team_member, team: destination_team, user: other_agent)
    conversation.update!(team: original_team)

    post "#{conversation_path}/assignments", headers: admin_headers, params: { team_id: destination_team.id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(conversation.reload.assignee_id).to be_nil

    post "#{conversation_path}/assignments", headers: admin_headers, params: { assignee_id: other_agent.id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(conversation.reload.assignee_id).to eq(other_agent.id)

    get "#{conversation_path}/messages", headers: agent_headers
    expect(response).to have_http_status(:ok)
    post "#{conversation_path}/messages", headers: agent_headers, params: { content: 'Old owner reply', message_type: 'outgoing' }, as: :json
    expect(response).to have_http_status(:unauthorized)
  end

  it 'keeps administrator access while ignoring ordinary team membership and implicit participation' do
    team = create(:team, account: account)
    create(:team_member, team: team, user: agent)
    create(:team_member, team: team, user: other_agent)
    conversation.update!(team: team, assignee: agent)
    conversation.conversation_participants.create!(user: other_agent)

    get conversation_path, headers: other_headers
    expect(response).to have_http_status(:unauthorized)
    get conversation_path, headers: admin_headers
    expect(response).to have_http_status(:ok)
  end

  it 'allows the assignee to grant and revoke read-only participant access' do
    conversation.conversation_participants.create!(user: other_agent)

    put "#{conversation_path}/participants", headers: agent_headers, params: { user_ids: [other_agent.id] }, as: :json
    expect(response).to have_http_status(:ok)
    get "#{api_path}/conversations", headers: other_headers
    expect(response.parsed_body.dig('data', 'payload').pluck('id')).to contain_exactly(conversation.display_id)
    post "#{conversation_path}/messages", headers: other_headers, params: { content: 'Viewer reply', message_type: 'outgoing' }, as: :json
    expect(response).to have_http_status(:unauthorized)
    put "#{conversation_path}/participants", headers: other_headers, params: { user_ids: [] }, as: :json
    expect(response).to have_http_status(:unauthorized)

    put "#{conversation_path}/participants", headers: agent_headers, params: { user_ids: [] }, as: :json
    expect(response).to have_http_status(:ok)
    get "#{conversation_path}/messages", headers: other_headers
    expect(response).to have_http_status(:unauthorized)
  end

  it 'retains existing shared inbox access when the workspace setting is disabled' do
    account.disable_features!('assigned_conversation_access')

    get conversation_path, headers: other_headers
    expect(response).to have_http_status(:ok)
  end
end
