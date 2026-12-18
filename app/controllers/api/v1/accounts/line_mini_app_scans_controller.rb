class Api::V1::Accounts::LineMiniAppScansController < Api::V1::Accounts::BaseController
  SCAN_ID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i

  def create
    return head :forbidden unless Current.account_user&.administrator? && Conversations::AssignedAccess.enabled?(Current.account)
    return head :unprocessable_entity unless valid_scan?

    link = contact_inbox
    Line::ContactProfile.sync(link, picture_url: params[:picture_url])
    result = Line::MiniAppScanService.new(
      contact_inbox: link, team: Current.account.teams.find_by(id: params[:team_id]),
      assignee_id: params[:assignee_id], scan_id: params[:scan_id].downcase,
      scanned_assignee_id: params[:scanned_assignee_id], scanned_team_id: params[:scanned_team_id]
    ).perform
    render json: result
  end

  private

  def contact_inbox
    inbox = Current.account.inboxes.where(channel_type: 'Channel::Line').find(params[:inbox_id])
    contact = Current.account.contacts.find(params[:contact_id])
    contact.contact_inboxes.find_by!(inbox: inbox, source_id: params[:source_id])
  end

  def valid_scan?
    params[:scan_id].is_a?(String) && SCAN_ID.match?(params[:scan_id]) && params[:source_id].is_a?(String) && params[:source_id].present?
  end
end
