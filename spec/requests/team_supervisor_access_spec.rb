require 'rails_helper'

RSpec.describe 'Team supervisor access', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, enable_auto_assignment: false) }
  let(:team) { create(:team, account: account, allow_auto_assign: false) }
  let(:agent) { create(:user, account: account) }
  let(:supervisor) { create(:user, account: account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:api) { "/api/v1/accounts/#{account.id}" }
  let(:team_api) { "#{api}/teams/#{team.id}/team_members" }
  let(:agent_headers) { { api_access_token: agent.access_token.token } }
  let(:admin_headers) { { api_access_token: admin.access_token.token } }
  let(:supervisor_headers) { { api_access_token: supervisor.access_token.token } }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, team: team, assignee: agent) }
  let(:conversation_api) { "#{api}/conversations/#{conversation.display_id}" }

  before do
    skip 'Assigned conversation access is a Community Edition setting' if ChatwootApp.enterprise?

    account.enable_features!('assigned_conversation_access')
    create(:inbox_member, inbox: inbox, user: agent)
    create(:inbox_member, inbox: inbox, user: supervisor)
    create(:team_member, team: team, user: agent)
    create(:team_member, team: team, user: supervisor, role: :supervisor)
  end

  it 'lists and searches only the conversations in the teams the supervisor manages' do
    other = create(:team, account: account, allow_auto_assign: false)
    create(:team_member, team: other, user: supervisor)
    restricted = create(:conversation, account: account, inbox: inbox, team: other, assignee: agent)
    unassigned = create(:conversation, account: account, inbox: inbox, team: team)
    allowed_message = create(:message, account: account, inbox: inbox, conversation: conversation, content: 'Referral for managed team')
    create(:message, account: account, inbox: inbox, conversation: restricted, content: 'Referral for another team')

    get "#{api}/conversations", headers: supervisor_headers, params: { inbox_id: inbox.id, assignee_type: 'all' }
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('data', 'payload').pluck('id')).to contain_exactly(conversation.display_id, unassigned.display_id)
    get "#{api}/search/messages", headers: supervisor_headers, params: { q: 'Referral' }
    expect(response.parsed_body.dig('payload', 'messages').pluck('id')).to contain_exactly(allowed_message.id)
    get "#{api}/conversations/#{restricted.display_id}", headers: supervisor_headers
    expect(response).to have_http_status(:unauthorized)
  end

  it 'requires a supervisor to take ownership before replying' do
    get "#{conversation_api}/messages", headers: supervisor_headers
    expect(response).to have_http_status(:ok)
    post "#{conversation_api}/messages", headers: supervisor_headers, params: { content: 'Before takeover', message_type: 'outgoing' }, as: :json
    expect(response).to have_http_status(:unauthorized)
    post "#{conversation_api}/assignments", headers: supervisor_headers, params: { team_id: team.id }, as: :json
    expect(response).to have_http_status(:unauthorized)

    post "#{conversation_api}/assignments", headers: supervisor_headers, params: { assignee_id: supervisor.id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(conversation.reload.assignee).to eq(supervisor)
    post "#{conversation_api}/messages", headers: supervisor_headers, params: { content: 'After takeover', message_type: 'outgoing' }, as: :json
    expect(response).to have_http_status(:ok)
    get "#{conversation_api}/messages", headers: agent_headers
    expect(response).to have_http_status(:ok)
  end

  it 'allows the supervisor to manage teammates and viewers without taking ownership' do
    successor = create(:user, account: account)
    create(:inbox_member, inbox: inbox, user: successor)
    create(:team_member, team: team, user: successor)

    put "#{conversation_api}/participants", headers: supervisor_headers, params: { user_ids: [successor.id] }, as: :json
    expect(response).to have_http_status(:ok)
    expect(conversation.conversation_participants.with_read_access.pluck(:user_id)).to contain_exactly(successor.id)

    post "#{conversation_api}/assignments", headers: supervisor_headers, params: { assignee_id: successor.id }, as: :json
    expect(response).to have_http_status(:ok)
    expect(conversation.reload.assignee).to eq(successor)
    expect(conversation.conversation_participants.with_read_access.pluck(:user_id)).to include(agent.id)

    post "#{conversation_api}/messages", headers: supervisor_headers, params: { content: 'Supervisor reply', message_type: 'outgoing' }, as: :json
    expect(response).to have_http_status(:unauthorized)
  end

  it 'exposes team roles and only lets workspace administrators change them' do
    get team_api, headers: admin_headers
    expect(response.parsed_body).to include(hash_including('id' => supervisor.id, 'team_role' => 'supervisor', 'role' => 'agent'))
    roster = { user_ids: [agent.id, supervisor.id], supervisor_ids: [] }

    patch team_api, headers: supervisor_headers, params: roster, as: :json
    expect(response).to have_http_status(:unauthorized)
    patch team_api, headers: admin_headers, params: roster, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include(hash_including('id' => supervisor.id, 'team_role' => 'member'))
    get conversation_api, headers: supervisor_headers
    expect(response).to have_http_status(:unauthorized)
    patch team_api, headers: admin_headers, params: roster.merge(supervisor_ids: [supervisor.id]), as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include(hash_including('id' => supervisor.id, 'team_role' => 'supervisor'))
  end
end
