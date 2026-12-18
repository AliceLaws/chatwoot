require 'rails_helper'

RSpec.describe 'LINE MINI App scans', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:adviser) { create(:user, account: account) }
  let(:supervisor) { create(:user, account: account) }
  let(:successor) { create(:user, account: account) }
  let(:team) { create(:team, account: account, allow_auto_assign: true) }
  let(:other_team) { create(:team, account: account) }
  let(:inbox) { create(:inbox, account: account, channel: build(:channel_line, account: account, inbox: nil)) }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox) }
  let(:api) { "/api/v1/accounts/#{account.id}" }
  let(:first_scan) { SecureRandom.uuid }
  let(:second_scan) { SecureRandom.uuid }

  before do
    skip 'LINE MINI App scans depend on CE assigned conversation access' if ChatwootApp.enterprise?

    account.enable_features!('assigned_conversation_access')
    inbox.update!(enable_auto_assignment: true)
    [adviser, supervisor, successor].each { |user| create(:inbox_member, inbox: inbox, user: user) }
    create(:team_member, team: team, user: adviser)
    create(:team_member, team: team, user: supervisor, role: :supervisor)
    create(:team_member, team: other_team, user: successor)
  end

  def scan(scan_id:, actor: admin, source_id: contact_inbox.source_id, **target)
    post "#{api}/line_mini_app_scans", headers: { api_access_token: actor.access_token.token }, as: :json,
                                       params: { inbox_id: inbox.id, contact_id: contact.id, source_id: source_id,
                                                 scan_id: scan_id, **target }
  end

  it 'uses the named adviser and treats an identical request as a retry' do
    other_admin = create(:user, account: account, role: :administrator)
    scan(scan_id: first_scan, team_id: team.id, assignee_id: adviser.id)
    expect(response).to have_http_status(:ok)
    conversation = contact_inbox.conversations.sole
    expect(conversation).to have_attributes(assignee_id: adviser.id, team_id: team.id)
    expect(response.parsed_body).to include('adviser_name' => adviser.name, 'repeated' => false, 'adviser_avatar_url' => nil)
    alerts = Notification.line_mini_app_alerts.where(primary_actor: conversation)
    expect(alerts.pluck(:user_id)).to contain_exactly(admin.id, other_admin.id, supervisor.id)
    expect(alerts.find_by!(user: admin).push_message_body).to include(contact.name, team.name, adviser.name)

    expect do
      scan(scan_id: first_scan, team_id: team.id, assignee_id: adviser.id)
    end.not_to change(Notification.line_mini_app_alerts, :count)
    expect(contact_inbox.conversations.sole).to eq(conversation)
  end

  it 'preserves the owner, team, and readers and alerts the current supervisor once per new scan' do
    adviser.avatar.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: 'avatar.png', content_type: 'image/png')
    scan(scan_id: first_scan, team_id: team.id, assignee_id: adviser.id)
    avatar = response.parsed_body.fetch('adviser_avatar_url')
    expect(avatar).to include('/rails/active_storage/')
    conversation = contact_inbox.conversations.sole
    conversation.grant_participant_read_access!(supervisor.id)

    [second_scan, second_scan].each { |id| scan(scan_id: id, team_id: other_team.id, assignee_id: successor.id) }
    expect(response.parsed_body).to include('adviser_name' => adviser.name, 'team_name' => team.name, 'repeated' => true)
    expect(response.parsed_body.fetch('adviser_avatar_url')).to eq(avatar)
    expect(conversation.reload).to have_attributes(assignee_id: adviser.id, team_id: team.id)
    expect(conversation.conversation_participants.with_read_access.pluck(:user_id)).to contain_exactly(supervisor.id)
    alerts = Notification.line_mini_app_alerts.where(primary_actor: conversation)
    expect(alerts.pluck(:user_id)).to contain_exactly(admin.id, admin.id, supervisor.id, supervisor.id)
    expect(alerts.order(:id).last.secondary_actor).to be_private
  end

  it 'lists the alert for the supervisor and hides it after the role is removed' do
    scan(scan_id: first_scan, team_id: team.id, assignee_id: adviser.id)
    scan(scan_id: second_scan, team_id: team.id)
    alert = Notification.line_mini_app_alerts.where(primary_actor: contact_inbox.conversations.sole, user: supervisor).order(:id).last

    get "#{api}/notifications", headers: { api_access_token: supervisor.access_token.token }
    expect(response.parsed_body.dig('data', 'payload')).to include(hash_including('id' => alert.id, 'available' => true))
    expect(alert).to be_recipient_can_receive_conversation
    team.team_members.find_by!(user: supervisor).member!
    expect(alert.reload).not_to be_recipient_can_receive_conversation
    get "#{api}/notifications", headers: { api_access_token: supervisor.access_token.token }
    expect(response.parsed_body.dig('data', 'payload').pluck('id')).not_to include(alert.id)
  end

  it 'names the QR owner separately from the current adviser in a private repeat alert' do
    account.update!(locale: :zh_TW)
    team.update!(name: 'kia 北台中營業所')
    scan(scan_id: first_scan, team_id: team.id, assignee_id: adviser.id)
    conversation = contact_inbox.conversations.sole
    expect(response.parsed_body.fetch('conversation_id')).to eq(conversation.display_id)
    scan(scan_id: second_scan, team_id: team.id, scanned_assignee_id: supervisor.id)
    note = conversation.messages.where(private: true).last
    expect(note.content).to include("目前負責：#{adviser.name}（KIA 北台中營業所）", "本次掃描：#{supervisor.name}（KIA 北台中營業所）")
    expect(conversation.reload.assignee).to eq(adviser)
    expect(response.parsed_body).not_to include('scanned_assignee_id')
  end

  it 'identifies a different team QR without transferring or naming an adviser while waiting' do
    account.update!(locale: :zh_TW)
    scan(scan_id: first_scan, team_id: team.id)
    scan(scan_id: second_scan, team_id: other_team.id, scanned_team_id: other_team.id)
    conversation = contact_inbox.conversations.sole
    note = conversation.messages.where(private: true).last
    expect(note.content).to include('尚未指派', "本次掃描：#{other_team.display_name}（團隊碼）")
    expect(note.content).not_to include('已保留原負責人')
    expect(conversation).to have_attributes(team_id: team.id, assignee_id: nil)
  end

  it 'returns a valid conversation id and no adviser on the very first team scan' do
    scan(scan_id: first_scan, team_id: team.id)
    id = contact_inbox.conversations.sole.display_id
    expect(id).to be_positive
    expect(response.parsed_body).to include('conversation_id' => id, 'adviser_name' => nil, 'repeated' => false)
  end

  it 'queues team scans without a primary assignee even with automatic assignment enabled' do
    scan(scan_id: first_scan, team_id: team.id)
    conversation = contact_inbox.conversations.sole
    expect(conversation).to have_attributes(assignee_id: nil, team_id: team.id)
    expect(Conversation.automatically_assignable).not_to exist(conversation.id)
    expect(Notification.line_mini_app_alerts.find_by!(primary_actor: conversation).push_message_body).to include('awaiting assignment', team.name)

    scan(scan_id: second_scan, team_id: other_team.id, assignee_id: successor.id)
    expect(response.parsed_body).to include('adviser_name' => nil, 'team_name' => team.name, 'repeated' => true)
    expect(conversation.reload).to have_attributes(assignee_id: nil, team_id: team.id)

    post "#{api}/conversations/#{conversation.display_id}/assignments",
         params: { assignee_id: supervisor.id }, headers: { api_access_token: supervisor.access_token.token }, as: :json
    expect(response).to have_http_status(:ok)
    expect(conversation.reload.assignee).to eq(supervisor)
  end

  it 'assigns a waiting conversation to the adviser whose QR code was scanned in the same team' do
    scan(scan_id: first_scan, team_id: team.id)
    conversation = contact_inbox.conversations.sole

    [second_scan, second_scan].each { |id| scan(scan_id: id, team_id: team.id, assignee_id: adviser.id) }

    expect(response.parsed_body).to include('conversation_id' => conversation.display_id, 'adviser_name' => adviser.name, 'repeated' => true)
    expect(conversation.reload).to have_attributes(assignee_id: adviser.id, team_id: team.id)
    expect(conversation).not_to be_line_mini_app_manual_assignment
    expect(contact_inbox.conversations.sole).to eq(conversation)
    alerts = Notification.line_mini_app_alerts.where(primary_actor: conversation)
    expect(alerts.pluck(:user_id)).to contain_exactly(admin.id, admin.id, supervisor.id, supervisor.id)
    expect(alerts.order(:id).last.push_message_body).to include('scanned an adviser QR code', adviser.name, team.name)
  end

  it 'keeps a known team but does not assign an unconfirmed or supervisory adviser' do
    adviser.update!(confirmed_at: nil)
    scan(scan_id: first_scan, team_id: team.id, assignee_id: adviser.id)
    expect(response).to have_http_status(:ok)
    expect(contact_inbox.conversations.sole).to have_attributes(assignee_id: nil, team_id: team.id)

    another_contact = create(:contact, account: account)
    another_line_link = create(:contact_inbox, contact: another_contact, inbox: inbox)
    post "#{api}/line_mini_app_scans", headers: { api_access_token: admin.access_token.token }, as: :json,
                                       params: { inbox_id: inbox.id, contact_id: another_contact.id, source_id: another_line_link.source_id,
                                                 scan_id: SecureRandom.uuid, team_id: team.id, assignee_id: supervisor.id }
    expect(response).to have_http_status(:ok)
    expect(another_line_link.conversations.sole).to have_attributes(assignee_id: nil, team_id: team.id)
  end

  it 'assigns an eligible personal QR without a team and alerts administrators on repeat' do
    freelancer = create(:user, account: account)
    create(:inbox_member, inbox: inbox, user: freelancer)
    scan(scan_id: first_scan, assignee_id: freelancer.id)
    expect(response).to have_http_status(:ok)
    conversation = contact_inbox.conversations.sole
    expect(conversation).to have_attributes(assignee_id: freelancer.id, team_id: nil)

    scan(scan_id: second_scan, team_id: team.id)
    expect(response.parsed_body).to include('adviser_name' => freelancer.name, 'repeated' => true)
    expect(Notification.line_mini_app_alerts.where(primary_actor: conversation).pluck(:user_id)).to contain_exactly(admin.id, admin.id)
  end

  it 'leaves the conversation for administrators when neither a team nor a person matches' do
    scan(scan_id: first_scan, team_id: 0, assignee_id: 0)
    expect(response).to have_http_status(:ok)
    conversation = contact_inbox.conversations.sole
    expect(conversation).to have_attributes(assignee_id: nil, team_id: nil)
    expect(Notification.line_mini_app_alerts.find_by!(primary_actor: conversation).push_message_body).to include('an administrator')

    scan(scan_id: second_scan, team_id: team.id, assignee_id: adviser.id)
    expect(conversation.reload).to have_attributes(assignee_id: nil, team_id: nil)
    expect(Notification.line_mini_app_alerts.where(primary_actor: conversation).pluck(:user_id)).to contain_exactly(admin.id, admin.id)
  end

  it 'protects the original owner on an existing resolved LINE conversation' do
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                                         team: team, assignee: adviser, status: :resolved)
    scan(scan_id: first_scan, team_id: other_team.id, assignee_id: successor.id)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('conversation_id' => conversation.display_id, 'repeated' => true)
    expect(conversation.reload).to have_attributes(assignee_id: adviser.id, status: 'resolved')
  end

  it 'rejects agent credentials and a LINE source ID that is not linked to the contact' do
    scan(scan_id: first_scan, actor: adviser)
    expect(response).to have_http_status(:forbidden)
    scan(scan_id: first_scan, source_id: 'different-line-user')
    expect(response).to have_http_status(:not_found)
    expect(contact_inbox.conversations).to be_empty
  end
  it 'fills the LINE identifier, queues the verified picture, and attributes both scan assignments to the system' do
    uid = "U#{'a' * 32}"
    contact_inbox.update!(source_id: uid)
    picture = 'https://profile.line-scdn.net/photo'
    expect(Avatar::AvatarFromUrlJob).to receive(:perform_later).with(contact, picture)
    expect(Conversations::ActivityMessageJob).to receive(:perform_later).with(anything, hash_including(content: "Assigned to #{team.display_name} by System"))
    scan(scan_id: first_scan, team_id: team.id, picture_url: picture)
    expect(contact.reload.identifier).to eq("line:#{uid}")
    expect(account.contacts.resolved_contacts).to include(contact)
    expect(Conversations::ActivityMessageJob).to receive(:perform_later).with(anything, hash_including(content: "Assigned to #{adviser.name} by System"))
    scan(scan_id: second_scan, team_id: team.id, assignee_id: adviser.id)
    expect(contact_inbox.conversations.sole.assignee).to eq(adviser)
  end

  it 'keeps the human actor for a manual reassignment after the scan' do
    scan(scan_id: first_scan, team_id: team.id)
    conversation = contact_inbox.conversations.sole
    expect(Conversations::ActivityMessageJob).to receive(:perform_later).with(
      anything, hash_including(content: "Assigned to #{adviser.name} by #{admin.name}")
    )
    post "#{api}/conversations/#{conversation.display_id}/assignments", headers: { api_access_token: admin.access_token.token },
                                                                      as: :json, params: { assignee_id: adviser.id }
    expect(response).to have_http_status(:ok)
  end

  it 'preserves existing identifiers and ignores non-LINE picture URLs' do
    contact.update!(identifier: 'crm:123')
    contact_inbox.update!(source_id: "U#{'b' * 32}")
    expect(Avatar::AvatarFromUrlJob).not_to receive(:perform_later)
    scan(scan_id: first_scan, picture_url: 'https://profile.line-scdn.net.example.org/avatar')
    expect(response).to have_http_status(:ok)
    expect(contact.reload.identifier).to eq('crm:123')
  end
end
