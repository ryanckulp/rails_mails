module RailsMails
  class MailLogsController < ApplicationController
    def index
      logs = MailLog.order(created_at: :desc, id: :desc)
      logs = logs.search(params[:q]) if params[:q].present?
      logs = logs.to_address(params[:to]) if params[:to].present?
      logs = logs.for_mailer_action(params[:mailer_action]) if params[:mailer_action].present?
      logs = logs.with_status(params[:status]) if MailLog::STATUSES.include?(params[:status])
      from, to = parse_date(params[:from_date]), parse_date(params[:to_date])
      logs = logs.where(created_at: from.beginning_of_day..) if from
      logs = logs.where(created_at: ..to.end_of_day) if to
      @page = params[:page].to_s.to_i.clamp(1, 10_000)
      @logs, @has_next = helpers.rails_mails_pagination(logs, @page)
      @mailer_actions = mailer_actions
    end

    def show
      @log = MailLog.find(params[:id])
      requested = params[:view].presence || RailsMails.config.default_view.to_s
      @html_available = RailsMails.config.html_preview && @log.html_body.present?
      @view = requested == "html" && @html_available ? "html" : "text"
    end

    private

    # DISTINCT over the whole table is too slow to run on every page load.
    def mailer_actions
      Rails.cache.fetch("rails_mails/mailer_actions/#{MailLog.table_name}", expires_in: 10.minutes) do
        MailLog.distinct.order(:mailer, :action).pluck(:mailer, :action).map { |m, a| "#{m}##{a}" }
      end
    end

    def parse_date(value)
      value.present? ? Date.iso8601(value.to_s) : nil
    rescue ArgumentError
      nil
    end
  end
end
