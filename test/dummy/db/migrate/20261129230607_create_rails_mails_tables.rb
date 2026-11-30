class CreateRailsMailsTables < ActiveRecord::Migration[7.1]
  def change
    create_table :mail_logs do |t|
      t.string :mailer
      t.string :action
      t.string :status, null: false, default: "delivered"
      # `to` stays a string so it can be indexed portably (MySQL can't index text without a
      # prefix length); rails_mails truncates it to 255 characters at an address boundary.
      # cc, bcc and subject can be longer, so they are text.
      t.string :to
      t.text :cc
      t.text :bcc
      t.string :from
      t.string :reply_to
      t.text :subject
      t.text :text_body, limit: 16_777_215
      t.text :html_body, limit: 16_777_215
      t.json :attachments
      t.string :message_id
      t.string :provider_message_id
      t.references :recipient, polymorphic: true, type: :bigint, index: false, foreign_key: false
      t.references :broadcast, index: false, foreign_key: false
      t.text :error, limit: 16_777_215
      t.datetime :created_at, null: false
    end

    add_index :mail_logs, :to
    add_index :mail_logs, :created_at
    add_index :mail_logs, [ :mailer, :action ]
    add_index :mail_logs, [ :recipient_type, :recipient_id ]
    add_index :mail_logs, :broadcast_id
    add_index :mail_logs, :provider_message_id

    create_table :mail_broadcasts do |t|
      t.text :subject
      t.text :body, limit: 16_777_215
      t.string :from
      t.string :reply_to
      t.string :message_stream
      t.integer :recipient_count, null: false, default: 0
      t.bigint :sent_by_id
      t.string :sent_by_label
      t.string :status, null: false, default: "sending"
      t.string :idempotency_key
      t.timestamps
    end

    add_index :mail_broadcasts, :idempotency_key, unique: true

    create_table :mail_broadcast_recipients do |t|
      t.references :broadcast, null: false, index: false, foreign_key: false
      t.references :recipient, polymorphic: true, type: :bigint, index: false, foreign_key: false
      t.string :email
      t.string :status, null: false, default: "pending"
      t.text :error, limit: 16_777_215
      t.string :skip_reason
      t.integer :attempts, null: false, default: 0
      t.references :mail_log, index: false, foreign_key: false
      t.timestamps
    end

    add_index :mail_broadcast_recipients, [ :broadcast_id, :recipient_type, :recipient_id ], unique: true, name: "index_rails_mails_recipients_on_broadcast_and_recipient"
    add_index :mail_broadcast_recipients, [ :broadcast_id, :status ]
  end
end
