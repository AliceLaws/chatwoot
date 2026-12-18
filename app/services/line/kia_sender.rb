class Line::KiaSender
  pattr_initialize [:message!]

  CHANNEL_ID = '2012848841'.freeze

  def perform
    person = message.sender
    return unless message.outgoing? && person.is_a?(User)

    name = person.name.to_s.squish
    return if name.blank? || name.match?(/line/i)

    name = name.each_grapheme_cluster.take(20).join
    name = name.chop while name.encode('UTF-16LE').bytesize > 40
    return if name.blank?

    { name: name, iconUrl: icon_url(person) }.compact
  end

  private

  def icon_url(person)
    blob = person.avatar.blob
    return unless valid_icon?(blob)

    url = Rails.application.routes.url_helpers.rails_storage_proxy_url(blob, protocol: 'https')
    url if url.bytesize <= 2000 && url.start_with?('https://')
  rescue StandardError => e
    Rails.logger.warn("[LINE] Sender icon unavailable for user #{person.id}: #{e.class}")
    nil
  end

  def valid_icon?(blob)
    return false unless blob&.content_type == 'image/png' && blob.byte_size <= 1.megabyte

    blob.metadata['width'].to_i.positive? && blob.metadata['width'] == blob.metadata['height']
  end
end
