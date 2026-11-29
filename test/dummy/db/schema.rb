# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_11_29_230607) do
  create_table "mail_broadcast_recipients", force: :cascade do |t|
    t.integer "broadcast_id", null: false
    t.string "recipient_type"
    t.integer "recipient_id"
    t.string "email"
    t.string "status", default: "pending", null: false
    t.text "error", limit: 16777215
    t.string "skip_reason"
    t.integer "attempts", default: 0, null: false
    t.integer "mail_log_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["broadcast_id", "recipient_type", "recipient_id"], name: "index_rails_mails_recipients_on_broadcast_and_recipient", unique: true
    t.index ["broadcast_id", "status"], name: "index_mail_broadcast_recipients_on_broadcast_id_and_status"
  end

  create_table "mail_broadcasts", force: :cascade do |t|
    t.string "subject"
    t.text "body", limit: 16777215
    t.string "from"
    t.string "reply_to"
    t.string "message_stream"
    t.integer "recipient_count", default: 0, null: false
    t.bigint "sent_by_id"
    t.string "sent_by_label"
    t.string "status", default: "sending", null: false
    t.string "idempotency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_mail_broadcasts_on_idempotency_key", unique: true
  end

  create_table "mail_logs", force: :cascade do |t|
    t.string "mailer"
    t.string "action"
    t.string "status", default: "delivered", null: false
    t.string "to"
    t.string "cc"
    t.string "bcc"
    t.string "from"
    t.string "reply_to"
    t.string "subject"
    t.text "text_body", limit: 16777215
    t.text "html_body", limit: 16777215
    t.json "attachments"
    t.string "message_id"
    t.string "provider_message_id"
    t.string "recipient_type"
    t.integer "recipient_id"
    t.integer "broadcast_id"
    t.text "error", limit: 16777215
    t.datetime "created_at", null: false
    t.index ["broadcast_id"], name: "index_mail_logs_on_broadcast_id"
    t.index ["created_at"], name: "index_mail_logs_on_created_at"
    t.index ["mailer", "action"], name: "index_mail_logs_on_mailer_and_action"
    t.index ["provider_message_id"], name: "index_mail_logs_on_provider_message_id"
    t.index ["recipient_type", "recipient_id"], name: "index_mail_logs_on_recipient_type_and_recipient_id"
    t.index ["to"], name: "index_mail_logs_on_to"
  end

  create_table "users", force: :cascade do |t|
    t.string "email"
    t.string "first_name"
    t.boolean "emails_off", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end
end
