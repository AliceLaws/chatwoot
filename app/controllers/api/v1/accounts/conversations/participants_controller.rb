class Api::V1::Accounts::Conversations::ParticipantsController < Api::V1::Accounts::Conversations::BaseController
  include Events::Types

  around_action :lock_read_access_changes, only: [:create, :update, :destroy], if: :restricted_participant_access?
  before_action :validate_participant_ids, only: [:create, :update]

  def show
    @participants = participant_scope
  end

  def create
    participant_ids_to_add = participants_to_be_added_ids

    ActiveRecord::Base.transaction do
      @participants = participant_ids_to_add.map { |user_id| add_participant(user_id) }
    end
    notify_participant_change(participant_ids_to_add)
  end

  def update
    participant_ids_to_add = participants_to_be_added_ids
    participant_ids_to_remove = participants_to_be_removed_ids
    changed_participant_ids = participant_ids_to_add + participant_ids_to_remove

    ActiveRecord::Base.transaction do
      participant_ids_to_add.each { |user_id| add_participant(user_id) }
      participant_ids_to_remove.each { |user_id| participant_scope.find_by(user_id: user_id)&.destroy }
    end
    notify_participant_change(changed_participant_ids)
    @participants = participant_scope.reload
    render action: 'show'
  end

  def destroy
    participant_ids_to_remove = current_participant_ids & participant_ids

    ActiveRecord::Base.transaction do
      participant_ids_to_remove.each { |user_id| participant_scope.find_by(user_id: user_id)&.destroy }
    end
    notify_participant_change(participant_ids_to_remove)
    head :ok
  end

  private

  def restricted_participant_access?
    Conversations::AssignedAccess.enabled?(Current.account)
  end

  def conversation_permission
    return super unless restricted_participant_access? && action_name != 'show'

    :manage_assignment?
  end

  def lock_read_access_changes
    @conversation.with_lock do
      authorize @conversation, :manage_assignment?
      yield
    end
    return unless @participant_access_changed

    notify_unread_count_change
    @conversation.dispatch_conversation_updated_event
  end

  def participant_scope
    participants = @conversation.conversation_participants
    restricted_participant_access? ? participants.with_read_access : participants
  end

  def add_participant(user_id)
    return @conversation.grant_participant_read_access!(user_id) if restricted_participant_access?

    @conversation.conversation_participants.find_or_create_by!(user_id: user_id)
  end

  def participants_to_be_added_ids
    participant_ids - current_participant_ids
  end

  def participants_to_be_removed_ids
    current_participant_ids - participant_ids
  end

  def current_participant_ids
    @current_participant_ids ||= participant_scope.pluck(:user_id)
  end

  def participant_ids
    @participant_ids ||= params[:user_ids].map(&:to_i)
  end

  def validate_participant_ids
    invalid_ids = participants_to_be_added_ids - @conversation.inbox.assignable_agents.map(&:id)
    return if invalid_ids.empty?

    render json: { error: 'Invalid participant IDs' }, status: :unprocessable_entity
  end

  def notify_unread_count_change
    return unless Current.account.feature_enabled?('conversation_unread_counts')
    return unless Current.account.feature_enabled?('unread_count_for_filters')

    Rails.configuration.dispatcher.dispatch(CONVERSATION_UNREAD_COUNT_CHANGED, Time.zone.now, conversation: @conversation)
  end

  def notify_participant_change(ids)
    return if ids.empty?

    if restricted_participant_access?
      @participant_access_changed = true
    else
      notify_unread_count_change
    end
  end
end
