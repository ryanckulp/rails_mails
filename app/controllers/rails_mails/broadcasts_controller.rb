module RailsMails
  class BroadcastsController < ApplicationController
    before_action { head :forbidden unless can_broadcast? }
    before_action :set_broadcast, only: %i[show cancel retry_failed]

    FORM_FIELDS = %i[from reply_to subject body recipients].freeze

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
      @idempotency_key = params[:idempotency_key].presence || SecureRandom.uuid
      build_preview
      render :new
    end

    def create
      @form = form_params
      @idempotency_key = params[:idempotency_key].to_s
      # Deliberately not in a transaction: the fan-out job is enqueued after create!'s own commit.
      broadcast = BroadcastSender.create!(params: form_params.merge(
        idempotency_key: @idempotency_key, confirm_count: params[:confirm_count]
      ), admin: rails_mails_admin)
      redirect_to broadcast_path(broadcast)
    rescue BroadcastSender::Invalid => e
      @errors = e.errors
      build_preview
      render :new, status: :unprocessable_entity
    end

    def test_send
      @form = form_params
      @idempotency_key = params[:idempotency_key].presence || SecureRandom.uuid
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

    private

    def set_broadcast
      @broadcast = Broadcast.find(params[:id])
    end

    def rails_mails_admin
      RailsMails.config.current_admin&.call(self)
    end

    def form_params
      params.permit(*FORM_FIELDS).to_h.symbolize_keys
    end

    # Read-only: resolves recipients and renders the first one. Creates nothing.
    def build_preview
      @errors ||= []
      @preview = { errors: [], sample: nil }
      @preview[:errors] << "Choose a sender" unless Array(RailsMails.config.senders).include?(@form[:from])
      @preview[:errors] << "Subject can't be blank" if @form[:subject].to_s.strip.empty?
      @preview[:errors] << "Body can't be blank" if @form[:body].to_s.strip.empty?
      renderer = TemplateRenderer.new(subject: @form[:subject], body: @form[:body])
      @preview[:errors].concat(renderer.errors)
      @resolved = RecipientResolver.call(@form[:recipients])
      @preview[:errors] << "No recipients to send to" if @resolved.sendable.empty?
      if @preview[:errors].empty? && !@resolved.over_limit
        begin
          @preview[:sample] = renderer.render(@resolved.sendable.first)
        rescue StandardError => e
          @preview[:errors] << e.message
        end
      end
    end
  end
end
