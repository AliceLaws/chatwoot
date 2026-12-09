class Api::V1::Accounts::Conversations::AssignmentsController < Api::V1::Accounts::Conversations::BaseController
  # assigns agent/team to a conversation
  def create
    if Conversations::AssignedAccess.enabled?(Current.account) && Current.account_user&.agent?
      @conversation.with_lock do
        authorize_assignment
        assign
      end
    else
      assign
    end
  end

  private

  def conversation_permission
    :show?
  end

  def authorize_assignment
    return if policy(@conversation).update?

    raise Pundit::NotAuthorizedError unless human_assignment?

    authorize @conversation, :manage_assignment?
    return if params[:assignee_id].blank? || @conversation.inbox.assignable_agents.any? { |user| user.id.to_s == params[:assignee_id].to_s }

    raise Pundit::NotAuthorizedError
  end

  def human_assignment?
    params.key?(:assignee_id) && !agent_bot_assignment? && !params.key?(:team_id)
  end

  def assign
    if params.key?(:assignee_id) || agent_bot_assignment?
      set_agent
    elsif params.key?(:team_id)
      set_team
    else
      render json: nil
    end
  end

  def set_agent
    resource = Conversations::AssignmentService.new(
      conversation: @conversation,
      assignee_id: params[:assignee_id],
      assignee_type: params[:assignee_type]
    ).perform

    render_agent(resource)
  end

  def render_agent(resource)
    case resource
    when User
      render partial: 'api/v1/models/agent', formats: [:json], locals: { resource: resource }
    when AgentBot
      render partial: 'api/v1/models/agent_bot_slim', formats: [:json], locals: { resource: resource }
    else
      render json: nil
    end
  end

  def set_team
    team_id = params[:team_id].to_i
    @team = team_id.positive? ? Current.account.teams.find(team_id) : nil
    @conversation.with_lock do
      @conversation.update!(team: @team)
    end
    render json: @team
  end

  def agent_bot_assignment?
    params[:assignee_type].to_s == 'AgentBot'
  end
end

Api::V1::Accounts::Conversations::AssignmentsController.prepend_mod_with(
  'Api::V1::Accounts::Conversations::AssignmentsController'
)
