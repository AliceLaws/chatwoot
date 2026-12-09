class Api::V1::Accounts::TeamMembersController < Api::V1::Accounts::BaseController
  before_action :fetch_team
  before_action :check_authorization
  before_action :validate_member_id_params, only: [:create, :update, :destroy]
  before_action :validate_supervisor_ids, only: :update, if: -> { params.key?(:supervisor_ids) }

  def index
    @team_members = @team.team_members.map(&:user)
  end

  def create
    @team.with_lock do
      @team_members = @team.add_members(members_to_be_added_ids)
    end
  end

  def update
    @team.with_lock do
      @team.add_members(members_to_be_added_ids)
      @team.remove_members(members_to_be_removed_ids)
      update_supervisors if params.key?(:supervisor_ids)
    end
    @team.update_account_cache if params.key?(:supervisor_ids)
    @team_members = @team.members
    render action: 'create'
  end

  def destroy
    @team.with_lock do
      @team.remove_members(params[:user_ids])
    end
    head :ok
  end

  private

  def update_supervisors
    supervisors = params[:supervisor_ids]
    @team.team_members.supervisor.where.not(user_id: supervisors).find_each(&:member!)
    @team.team_members.member.where(user_id: supervisors).find_each(&:supervisor!)
  end

  def validate_supervisor_ids
    ids = params[:supervisor_ids]
    selected_agents = ids.is_a?(Array) && ids.all?(Integer) && (ids - params[:user_ids].map(&:to_i)).empty?
    return if selected_agents && @team.account.agents.where(id: ids).count == ids.uniq.size

    render_could_not_create_error('Supervisor IDs must be selected team members with the agent role')
  end

  def members_to_be_added_ids
    params[:user_ids] - current_members_ids
  end

  def members_to_be_removed_ids
    current_members_ids - params[:user_ids]
  end

  def current_members_ids
    @current_members_ids ||= @team.members.pluck(:id)
  end

  def fetch_team
    @team = Current.account.teams.find(params[:team_id])
  end

  def validate_member_id_params
    invalid_ids = params[:user_ids].map(&:to_i) - @team.account.user_ids

    render json: { error: 'Invalid User IDs' }, status: :unauthorized and return if invalid_ids.present?
  end
end
