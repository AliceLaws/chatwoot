require 'rails_helper'

RSpec.describe Line::IncomingMessageService do
  let(:account) { create(:account) }
  let(:channel) { build(:channel_line, line_channel_id: '2012848841', account: account, inbox: nil) }
  let(:inbox) { create(:inbox, account: account, channel: channel) }
  let(:customer) { create(:contact, account: account) }
  let(:source) { create(:contact_inbox, inbox: inbox, contact: customer) }
  let(:adviser) { create(:user, name: '測試顧問', account: account) }
  let(:event) { { type: 'follow', mode: 'active', source: { type: 'user', userId: source.source_id } }.with_indifferent_access }

  def follow
    described_class.new(inbox: inbox, params: { events: [event] }).perform
  end

  before do
    profile = { displayName: '測試客戶', userId: source.source_id }
    allow(inbox.channel.client).to receive(:get_profile).and_return(instance_double(Net::HTTPResponse, body: profile.to_json))
  end

  it 'fills in missing contact details when a previously scanned customer follows' do
    source.update!(source_id: "U#{'d' * 32}")
    profile = { displayName: '測試', userId: source.source_id, pictureUrl: 'https://profile.line-scdn.net/avatar' }
    allow(inbox.channel.client).to receive(:get_profile).and_return(instance_double(Net::HTTPResponse, body: profile.to_json))
    expect(Avatar::AvatarFromUrlJob).to receive(:perform_later).with(customer, profile[:pictureUrl])
    follow
    expect(customer.reload.identifier).to eq("line:#{source.source_id}")
  end

  it 'greets once using the assigned adviser without changing ownership' do
    create(:inbox_member, inbox: inbox, user: adviser)
    conversation = create(:conversation, contact: customer, contact_inbox: source, inbox: inbox, account: account, assignee: adviser)
    2.times { follow }
    message = conversation.messages.template.sole
    expect(message.content).to include('測試客戶您好！', '我是您的專屬業務 測試顧問。')
    expect(message.private).to be(false)
    expect(conversation.reload.assignee).to eq(adviser)
    expect(Line::KiaSender.new(message: message.reload).perform).to be_nil
  end

  it 'dispatches the public welcome to the customer through Chatwoot' do
    follow
    message = inbox.messages.template.sole
    expect(Line::KiaSender.new(message: message).perform).to be_nil
    client = instance_double(Line::Bot::Client)
    allow(Line::Bot::Client).to receive(:new).and_return(client)
    expect(client).to receive(:push_message).with(source.source_id, hash_including(type: 'text', text: message.content))
    SendReplyJob.perform_now(message.id)
  end

  it 'uses the official name when nobody is assigned' do
    follow
    expect(inbox.messages.template.sole.content).to include('我們會安排專人為您服務。')
  end

  it 'skips unblocks and standby events' do
    event[:follow] = { isUnblocked: true }
    follow
    event.delete(:follow)
    event[:mode] = 'standby'
    follow
    expect(inbox.messages.template).to be_empty
  end
end
