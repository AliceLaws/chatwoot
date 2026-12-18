class Line::ContactProfile
  def self.sync(link, picture_url: nil)
    return unless link.source_id.to_s.match?(/\AU[0-9a-f]{32}\z/i)

    contact = link.contact
    return unless contact.account_id == link.inbox.account_id

    fill_identifier(contact, link.source_id)
    return if contact.avatar.attached? || !picture_url.is_a?(String)
    return unless picture_url.match?(%r{\Ahttps://(?:[a-z0-9-]+\.)*line-scdn\.net/}i)

    Avatar::AvatarFromUrlJob.perform_later(contact, picture_url)
  end

  def self.fill_identifier(contact, source_id)
    return if contact.identifier.present?

    contact.with_lock(requires_new: true) do
      contact.update!(identifier: "line:#{source_id}") if contact.identifier.blank?
    end
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
    # Never merge unrelated customer records or block a scan on an identifier conflict.
    Rails.logger.warn("LINE identifier unavailable for contact #{contact.id}: #{e.class}")
  end
end
