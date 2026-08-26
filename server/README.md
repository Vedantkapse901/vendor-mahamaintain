# Vendor KYC backend

Plain PHP + MariaDB backend for vendor login and onboarding/KYC: phone/OTP
login, DigiLocker identity verification, bank account penny-drop
verification, service categories, and selfie capture.

**Deployment target:** this app shares its backend and database with the
consumer MahaMaintain Pro app (`MAHAMAINTAINPRO` repo). That app's PHP files
already live at `https://digitrixmedia.com/mahamaintainpro/api/` and are
confirmed working. Every file in this folder (except `config.php.example`,
`README.md`, and `.gitignore`d `config.php`'s absence) gets uploaded into
that **same** `api/` folder via cPanel File Manager - not a separate
`/server/` path. None of the filenames here collide with the consumer app's
existing files, so nothing gets overwritten.

## Setup

1. **Create the tables.** In phpMyAdmin, run against `digitrix_maha_maintain_pro`:
   - [`create-vendor-tables.sql`](create-vendor-tables.sql) - `vendors` and
     `vendor_otp_storage` (this is a copy of the file already in the
     consumer app's repo; if it's already been run there, running it again
     is harmless - it's `CREATE TABLE IF NOT EXISTS`).
   - [`schema.sql`](schema.sql) - the KYC tables (`vendor_verifications`,
     `digilocker_oauth_sessions`, `vendor_bank_accounts`,
     `vendor_service_categories`, `vendor_selfies`). Service categories
     themselves reuse the consumer app's existing `service_categories`
     table (id, name, emoji, ...) rather than a separate list -
     `vendor_service_categories` just records which of those a vendor
     picked.
2. **Fill in `config.php`** (copy from `config.php.example` if you don't
   already have one - it's gitignored, never committed):
   - `DB_HOST` / `DB_NAME` / `DB_USER` / `DB_PASS` - your MariaDB credentials.
     Note: `send-vendor-otp.php`, `verify-vendor-otp.php` and
     `register-vendor.php` currently hardcode these inline (matching the
     consumer app's existing convention) rather than reading `config.php` -
     if you rotate the DB password, update it in all three of those files too.
   - `DIGILOCKER_CLIENT_ID`, `DIGILOCKER_CLIENT_SECRET`,
     `DIGILOCKER_REDIRECT_URI` - you only get these after your organization
     is registered and approved as a Requester at
     https://partners.apisetu.gov.in. Until then the DigiLocker endpoints
     will run but the calls will fail with an auth error.
   - `DIGILOCKER_REDIRECT_URI` must exactly match what you register with
     API Setu, and must point at
     `https://digitrixmedia.com/mahamaintainpro/api/digilocker_callback.php`.
   - `REQUIRED_DOC_TYPES` - the DigiLocker doctype codes that must be
     present for a vendor to move to `UNDER_REVIEW`. Confirm the exact
     codes for your required documents in the API Setu dashboard.
   - `RAZORPAY_KEY_ID` / `RAZORPAY_KEY_SECRET` - from a **RazorpayX**
     account (Fund Account Validation is a RazorpayX feature, separate from
     the standard Payments checkout already used in
     `payment_repository.dart`). Until you have these, `bank_verify_start.php`
     will run but the Razorpay calls will fail with an auth error.
   - `RAZORPAY_WEBHOOK_SECRET` - set this to match whatever secret you enter
     when you register `bank_verify_webhook.php` as a webhook URL in the
     Razorpay Dashboard (Account & Settings -> Webhooks), subscribed to
     "Fund Account Validation" events.
   - `SELFIE_UPLOAD_DIR` - defaults to `<this folder>/uploads/selfies`. Make
     sure the `uploads` folder (with `uploads/.htaccess`) ends up alongside
     the PHP files in the live `api/` folder, kept out of direct web access.
3. **Upload** every `.php` file in this folder, plus `uploads/.htaccess`,
   into `https://digitrixmedia.com/mahamaintainpro/api/` via cPanel File
   Manager. See the file list below.
4. **Flutter app config** already points at this shared folder - see
   `lib/config/kyc_backend_config.dart`. Nothing to change there unless the
   URL moves.

## Files to upload

- `config.php` (your real, filled-in one - not `config.php.example`)
- `send-vendor-otp.php`, `verify-vendor-otp.php`, `register-vendor.php`
  (phone/OTP login + account creation)
- `digilocker_start.php`, `digilocker_callback.php`, `verification_status.php`
- `bank_verify_start.php`, `bank_verify_webhook.php`, `bank_verify_status.php`
- `categories_list.php`, `vendor_categories_get.php`, `vendor_categories_save.php`
- `selfie_upload.php`, `selfie_status.php`
- `uploads/.htaccess` (create the `uploads` folder first, then upload this
  into it)

## Endpoints

**Login**
- `POST send-vendor-otp.php` - body `{"phone_number"}` (10 digits, no `+91`).
  Enforces a 60s resend cooldown per number.
- `POST verify-vendor-otp.php` - body `{"phone_number", "otp"}`. Returns
  `{"success", "exists", "vendor_id"?, "name"?, "email"?, "status"?}` -
  `exists: false` means the Flutter app needs to call `register-vendor.php`
  next. Max 5 wrong attempts per OTP before it's rejected outright.
- `POST register-vendor.php` - body `{"phone_number", "name", "email"?}`.
  Creates the `vendors` row (status `pending`) and returns `vendor_id`.

**DigiLocker**
- `POST digilocker_start.php` - body `{"vendor_id"}`, returns
  `{"authorization_url"}`.
- `GET digilocker_callback.php?code=...&state=...` - called by DigiLocker
  itself, never by Flutter.
- `GET verification_status.php?vendor_id=...` - polled by Flutter.

**Bank account (Razorpay penny-drop)**
- `POST bank_verify_start.php` - body
  `{"vendor_id", "account_holder_name", "account_number", "ifsc_code"}`.
  Starts a Fund Account Validation; result arrives later via webhook.
- `POST bank_verify_webhook.php` - called by Razorpay, never by Flutter.
- `GET bank_verify_status.php?vendor_id=...` - polled by Flutter.

**Service categories**
- `GET categories_list.php` - all active categories.
- `GET vendor_categories_get.php?vendor_id=...` - the vendor's selection.
- `POST vendor_categories_save.php` - body `{"vendor_id", "category_ids": [...]}`.

**Selfie**
- `POST selfie_upload.php` - multipart form, `vendor_id` + `selfie` file
  (JPEG/PNG, max 5 MB). One selfie per vendor.
- `GET selfie_status.php?vendor_id=...` - polled by Flutter.

## Design notes

- Every secret (`DIGILOCKER_CLIENT_SECRET`, `RAZORPAY_KEY_SECRET`,
  `RAZORPAY_WEBHOOK_SECRET`, DB credentials) only lives in PHP files on the
  server - none of it is ever sent to the Flutter app.
- OTPs are checked with `hash_equals` (timing-safe) and capped at 5 wrong
  attempts; `send-vendor-otp.php` enforces a 60s resend cooldown per number.
- DigiLocker access tokens and full bank account numbers are used once (to
  make the necessary API call) and then discarded - only the last 4 digits
  of an account number are stored, and no OAuth tokens are persisted.
- A vendor's `status` (`pending` / `active` / `suspended`) in the `vendors`
  table, and completing DigiLocker or the bank penny-drop, are separate
  concerns - none of them alone means a vendor is approved to work. There's
  no admin dashboard here yet; review directly in MariaDB, or ask for one to
  be built once you know how your team wants to review vendors end-to-end.
