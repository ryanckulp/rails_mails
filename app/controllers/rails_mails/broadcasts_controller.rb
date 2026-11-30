module RailsMails
  class BroadcastsController < ApplicationController
    before_action { head :forbidden unless can_broadcast? }
    before_action :set_broadcast, only: %i[show cancel retry_failed resume]

    FORM_FIELDS = BroadcastSender::CONTENT_FIELDS

    def index
      page = [ params[:page].to_i, 1 ].max
      @broadcasts, @has_next = helpers.rails_mails_pagination(Broadcast.order(id: :desc), page)
      @page = page
      @counts = BroadcastRecipient.where(broadcast_id: @broadcasts.map(&:id)).group(:broadcast_id, :status).count
    end

    def new
      @form = {}
    end

    def preview
      @form = form_params
      issue_idempotency_key
      build_preview
      render :new
    end

    def create
      @form = form_params
      @idempotency_key = params[:idempotency_key].to_s
      @content_digest = BroadcastSender.content_digest(@form)
      # Deliberately not in a transaction: the fan-out job is enqueued after create!'s own commit.
      broadcast = BroadcastSender.create!(params: form_params.merge(
        idempotency_key: @idempotency_key, confirm_count: params[:confirm_count]
      ), admin: rails_mails_admin)
      if broadcast.previously_new_record?
        redirect_to broadcast_path(broadcast)
      else
        redirect_to broadcast_path(broadcast), notice: "This broadcast was already submitted — showing the original."
      end
    rescue BroadcastSender::Invalid => e
      @errors = e.errors
      build_preview
      render :new, status: 422
    end

    def test_send
      @form = form_params
      issue_idempotency_key
      begin
        BroadcastSender.send_test!(params: form_params, admin: rails_mails_admin)
        flash.now[:notice] = "Test email sent to #{RailsMails.config.admin_email.call(rails_mails_admin)}"
      rescue BroadcastSender::Invalid => e
        flash.now[:alert] = e.errors.join("; ")
      end
      build_preview
      render :new
    end

    def show
      @counts = @broadcast.counts_by_status
      @recipients = @broadcast.recipients.includes(:mail_log).order(:id).limit(1000).to_a
    end

    def cancel
      BroadcastSender.cancel!(@broadcast)
      redirect_to broadcast_path(@broadcast), notice: "Broadcast cancelled"
    rescue BroadcastSender::Invalid => e
      redirect_to broadcast_path(@broadcast), alert: e.message
    end

    def retry_failed
      BroadcastSender.retry_failed!(@broadcast)
      redirect_to broadcast_path(@broadcast), notice: "Failed recipients re-queued"
    rescue BroadcastSender::Invalid => e
      redirect_to broadcast_path(@broadcast), alert: e.message
    end

    def resume
      BroadcastSender.resume!(@broadcast)
      redirect_to broadcast_path(@broadcast), notice: "Pending recipients re-queued"
    rescue BroadcastSender::Invalid => e
      redirect_to broadcast_path(@broadcast), alert: e.message
    end

    private

    # Reuses the posted key only while the content is what was previewed with it.
    def issue_idempotency_key
      @content_digest = BroadcastSender.content_digest(@form)
      posted = params[:idempotency_key].presence
      @idempotency_key = posted && params[:content_digest].to_s == @content_digest ? posted : SecureRandom.uuid
    end

    def set_broadcast
      @broadcast = Broadcast.find(params[:id])
    end

    def rails_mails_admin
      RailsMails.config.current_admin&.call(self)
    end

    def form_params
      params.slice(*FORM_FIELDS).permit(*FORM_FIELDS).to_h.symbolize_keys
    end

    # Read-only: validates exactly as create! would. Creates nothing.
    def build_preview
      @errors ||= []
      result = BroadcastSender.preview(params: @form)
      @preview = { errors: result.errors, sample: result.sample }
      @resolved = result.resolved || RecipientResolver::Result.new(sendable: [], skipped: [], unknown: [], duplicates: 0, over_limit: false)
    end
  end
end
