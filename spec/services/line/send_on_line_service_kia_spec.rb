require 'rails_helper'

RSpec.describe Line::SendOnLineService do
  let(:account) { create(:account) }
  let(:channel) { build(:channel_line, line_channel_id: '2012848841', account: account, inbox: nil) }
  let(:inbox) { create(:inbox, account: account, channel: channel) }
  let(:adviser) { create(:user, account: account, name: '測試顧問') }
  let(:admin) { create(:user, account: account, name: '管理員', role: :administrator) }
  let(:supervisor) { create(:user, account: account, name: '所長') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: adviser) }
  let(:client) { instance_double(Line::Bot::Client) }

  before do
    [adviser, supervisor].each { |person| create(:inbox_member, inbox: inbox, user: person) }
    allow(Line::Bot::Client).to receive(:new).and_return(client)
  end

  def reply(person)
    create(:message, message_type: :outgoing, account: account, inbox: inbox, conversation: conversation, sender: person)
  end

  it 'uses the actual administrator without transferring ownership' do
    expect(client).to receive(:push_message).with(anything, hash_including(sender: { name: admin.name }))
    described_class.new(message: reply(admin)).perform
    expect(conversation.reload.assignee).to eq(adviser)
  end

  it 'preserves the sender on queued messages when a supervisor takes over' do
    queued = reply(adviser)
    conversation.update!(assignee: supervisor)
    expect(client).to receive(:push_message).with(anything, hash_including(sender: { name: adviser.name })).ordered
    expect(client).to receive(:push_message).with(anything, hash_including(sender: { name: supervisor.name })).ordered
    described_class.new(message: queued.reload).perform
    described_class.new(message: reply(supervisor)).perform
  end

  it 'keeps the actual name without sending a JPEG as a LINE icon' do
    adviser.avatar.attach(io: StringIO.new('test'), filename: 'portrait.jpg', content_type: 'image/jpeg', identify: false)
    adviser.avatar.blob.update!(metadata: { 'width' => 256, 'height' => 256, 'analyzed' => true })
    expect(Line::KiaSender.new(message: reply(adviser)).perform).to eq(name: adviser.name)
  end

  it 'links the original square PNG without a resize or conversion' do
    adviser.avatar.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: 'avatar.png', content_type: 'image/png')
    adviser.avatar.blob.update!(metadata: { 'width' => 256, 'height' => 256, 'analyzed' => true })
    sender = Line::KiaSender.new(message: reply(adviser)).perform
    expect(sender[:iconUrl]).to match(%r{\Ahttps://.*/blobs/proxy/.*/avatar.png})
    adviser.avatar.blob.update!(metadata: { 'width' => 256, 'height' => 128 })
    expect(Line::KiaSender.new(message: reply(adviser)).perform).to eq(name: adviser.name)
  end
end
