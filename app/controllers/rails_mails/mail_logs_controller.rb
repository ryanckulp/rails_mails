module RailsMails
  class MailLogsController < ApplicationController
    def index
      logs = MailLog.order(created_at: :desc, id: :desc)
      logs = logs.search(params[:q]) if params[:q].present?
      logs = logs.where(contains_address_sql, ",#{params[:to].to_s.downcase.delete(' ')},") if params[:to].present?
      logs = logs.for_mailer_action(params[:mailer_action]) if params[:mailer_action].present?
      logs = logs.with_status(params[:status]) if MailLog::STATUSES.include?(params[:status])
      from, to = parse_date(params[:from_date]), parse_date(params[:to_date])
      logs = logs.where(created_at: from.beginning_of_day..) if from
      logs = logs.where(created_at: ..to.end_of_day) if to
      @page = [ params[:page].to_i, 1 ].max
      @logs, @has_next = helpers.rails_mails_pagination(logs, @page)
      @mailer_actions = MailLog.distinct.order(:mailer, :action).pluck(:mailer, :action).map { |m, a| "#{m}##{a}" }
    end

    def show
      @log = MailLog.find(params[:id])
      requested = params[:view].presence || RailsMails.config.default_view.to_s
      @view = requested == "html" && RailsMails.config.html_preview ? "html" : "text"
    end

    private

    def contains_address_sql
      col = MailLog.quoted_column(:to)
      "(',' || REPLACE(LOWER(#{col}), ' ', '') || ',') LIKE ('%' || ? || '%')"
    end

    def parse_date(value)
      value.present? ? Date.iso8601(value.to_s) : nil
    rescue ArgumentError
      nil
    end
  end
end
