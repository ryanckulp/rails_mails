module RailsMails
  # Plain-text, layout-free mailer used for broadcasts so each message reads like a 1:1 email.
  class BroadcastMailer < ActionMailer::Base
    def compose(to:, from:, reply_to:, subject:, body:, recipient: nil, broadcast_id: nil)
      rails_mails_recipient(recipient) if recipient
      @rails_mails_broadcast_id = broadcast_id

      headers = { to: to, from: from, subject: subject }
      headers[:reply_to] = reply_to if reply_to.present?
      mail(headers) { |format| format.text { render plain: body } }
      # The per-recipient ledger must see delivery errors even when the host sets
      # raise_delivery_errors = false (a global cattr, so set per message), or a failed
      # send would be recorded as sent.
      message.raise_delivery_errors = true
    end
  end
end
