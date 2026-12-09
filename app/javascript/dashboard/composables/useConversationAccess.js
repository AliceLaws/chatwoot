import { computed } from 'vue';
import { FEATURE_FLAGS } from 'dashboard/featureFlags';
import { isAIAssigneeType } from 'dashboard/helper/agentHelper';
import { useMapGetter } from './store';

export const useConversationAccess = () => {
  const conversation = useMapGetter('getSelectedChat');
  const user = useMapGetter('getCurrentUser');
  const role = useMapGetter('getCurrentRole');
  const accountId = useMapGetter('getCurrentAccountId');
  const flag = useMapGetter('accounts/isFeatureEnabledonAccount');
  const teams = useMapGetter('teams/getTeams');

  const restrictedAgent = computed(
    () =>
      flag.value?.(
        accountId.value,
        FEATURE_FLAGS.ASSIGNED_CONVERSATION_ACCESS
      ) && role.value === 'agent'
  );
  const canReplyToConversation = computed(() => {
    if (!restrictedAgent.value) return true;

    const { assignee: owner, assignee_type: assigneeType } =
      conversation.value?.meta || {};
    return (
      Boolean(owner) &&
      owner.id === user.value?.id &&
      !isAIAssigneeType(assigneeType)
    );
  });
  const canManageAssignment = computed(
    () =>
      canReplyToConversation.value ||
      Boolean(
        teams.value?.some(
          team =>
            team.id === conversation.value?.meta?.team?.id &&
            team.current_user_supervises
        )
      )
  );
  return { canReplyToConversation, canManageAssignment };
};
