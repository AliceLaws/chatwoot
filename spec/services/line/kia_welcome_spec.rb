require 'rails_helper'

RSpec.describe Line::KiaWelcome do
  subject(:text) { described_class.new(conversation: conversation, customer: '測試客戶').content }

  let(:conversation) { build(:conversation, team: team, assignee: adviser) }
  let(:adviser) { build(:user, name: '測試顧問') }
  let(:team) { build(:team, name: 'kia 北台中營業所', description: '地址：新地址\n電話：1234') }

  it 'formats the current description and introduces the assigned adviser' do
    expect(text).to include('我是 KIA 北台中營業所 的業務顧問 測試顧問', '預約試乘')
    expect(text).to end_with("地址：新地址\n電話：1234")
    expect(text).not_to match(/最新資訊|敬請期待|2535-6655/)
  end

  it 'preserves real line breaks and uses service wording' do
    team.name = 'kialcv 崇德服務廠'
    team.description = "營業時間：週一至週五\r\nhttps://example.com"
    expect(text).to include('KIALCV 崇德服務廠 的服務專員 測試顧問', '預約保養')
    expect(text).to end_with("營業時間：週一至週五\nhttps://example.com")
  end

  it 'does not fall back to previous branch details for blank descriptions' do
    team.description = "  \n "
    expect(text).not_to match(/地址|電話|\s\z/)
  end

  context 'without an adviser' do
    let(:adviser) { nil }

    it 'retains team details while awaiting assignment' do
      expect(text).to include('將由 KIA 北台中營業所 安排專人', '電話：1234')
      expect(text).not_to include('我是')
    end

    it 'omits missing team details' do
      conversation.team = nil
      expect(text).to include('我們會安排專人為您服務。')
      expect(text).not_to include('電話')
    end
  end
end
