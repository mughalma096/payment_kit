# PaymentKit

Ruby HTTP client for the [PaymentKit](https://docs.paymentkit.com) REST API.

This gem is a thin SDK: it authenticates requests, encodes JSON, follows redirects,
retries transient failures, maps API errors, and exposes resource methods that
return parsed JSON hashes.

## Requirements

- Ruby `>= 3.2`
- No runtime gem dependencies (uses stdlib `net/http`, `json`, `openssl`)

## Installation

Add the gem to your Gemfile:

```ruby
gem "payment_kit"
```

Then run:

```bash
bundle install
```

Or install it directly:

```bash
gem install payment_kit
```

## Quick start

```ruby
require "payment_kit"

PaymentKit.configure do |config|
  config.secret_key = ENV.fetch("PAYMENT_KIT_SECRET_KEY") # st_prod_...
  config.account_id = ENV.fetch("PAYMENT_KIT_ACCOUNT_ID") # acc_prod_...
end

client = PaymentKit::Client.new

customer = client.create_customer(
  email: "customer@example.com",
  name: "Acme Inc"
)

puts customer["id"]
```

## Configuration

### Global configuration

```ruby
PaymentKit.configure do |config|
  config.secret_key      = ENV.fetch("PAYMENT_KIT_SECRET_KEY")
  config.account_id      = ENV.fetch("PAYMENT_KIT_ACCOUNT_ID")
  config.signing_secret  = ENV["PAYMENT_KIT_SIGNING_SECRET"] # optional, for webhooks
  config.api_host        = "https://app.paymentkit.com/api"  # default
  config.open_timeout    = 10                                # seconds, default
  config.read_timeout    = 30                                # seconds, default
  config.max_retries     = 2                                 # default
end
```

| Option | Required | Default | Description |
|--------|----------|---------|-------------|
| `secret_key` | Yes* | — | Server secret token (`st_prod_...`). Never expose in browsers. |
| `account_id` | Yes* | — | Account external id (`acc_prod_...`) used in the API path. |
| `api_host` | No | `https://app.paymentkit.com/api` | API host root (without account id). |
| `base_url` | No | — | Full base URL override (`https://host/api/{account_id}`). Skips `account_id` when set. |
| `open_timeout` | No | `10` | TCP open timeout (seconds). |
| `read_timeout` | No | `30` | Response read timeout (seconds). |
| `max_retries` | No | `2` | Retries for transient HTTP statuses. |
| `signing_secret` | No | — | Webhook signing secret (`whsec_...`). |

\*Required unless you pass them (or `base_url`) when constructing `Client`.

Reset configuration in tests:

```ruby
PaymentKit.reset_configuration!
```

### Base URL resolution

Requests are sent to:

```text
{base_url}{path}
```

Where `base_url` is resolved as:

1. Explicit `base_url` if set (trailing slash removed), or
2. `{api_host}/{account_id}`

Examples:

```ruby
# Production-style
PaymentKit.configure do |c|
  c.secret_key = "st_prod_..."
  c.account_id = "acc_prod_abc"
end
# => https://app.paymentkit.com/api/acc_prod_abc

# Custom host
PaymentKit.configure do |c|
  c.secret_key = "st_prod_..."
  c.account_id = "acc_prod_abc"
  c.api_host   = "https://app.paymentkit.com/api"
end

# Full override (useful in tests)
client = PaymentKit::Client.new(
  secret_key: "st_test",
  base_url: "https://api.test/acc"
)
```

### Per-client configuration (recommended for multi-account)

Prefer explicit credentials on the client when serving multiple accounts:

```ruby
client = PaymentKit::Client.new(
  secret_key: ENV.fetch("PAYMENT_KIT_SECRET_KEY"),
  account_id: ENV.fetch("PAYMENT_KIT_ACCOUNT_ID"),
  open_timeout: 5,
  read_timeout: 20,
  max_retries: 3
)

client.base_url
# => "https://app.paymentkit.com/api/acc_prod_..."
```

Keyword arguments override the global `PaymentKit.configuration` for that instance only.

### Rails initializer example

```ruby
# config/initializers/payment_kit.rb
PaymentKit.configure do |config|
  config.secret_key     = Rails.application.credentials.dig(:payment_kit, :secret_key)
  config.account_id     = Rails.application.credentials.dig(:payment_kit, :account_id)
  config.signing_secret = Rails.application.credentials.dig(:payment_kit, :signing_secret)
end
```

## Client overview

`PaymentKit::Client` is the only network entry point.

- Auth: `Authorization: Bearer {secret_key}`
- Bodies: JSON (`Content-Type: application/json`)
- Responses: parsed JSON `Hash` (or `Array` for auto-paginated lists)
- POSTs: automatic `Idempotency-Key` (UUID) unless you pass one
- Redirects: follows HTTP `307` / `308` (PaymentKit path canonicalization)
- Retries: `408`, `409`, `429`, `500`, `502`, `503`, `504` with exponential backoff

```ruby
client = PaymentKit::Client.new
```

## Resource API

All methods return parsed JSON. Pass request bodies/query params as hashes
(symbol or string keys are fine).

### Customers

```ruby
customer = client.create_customer(email: "a@b.com", name: "Acme")
customer = client.retrieve_customer("cus_123")
customer = client.update_customer("cus_123", email: "new@b.com", name: "Acme")
```

### Checkout sessions

Used with PaymentKit.js via the session `secure_token`.

```ruby
session = client.create_checkout_session(
  customer_id: "cus_123",
  success_url: "https://example.com/success",
  return_url: "https://example.com/cancel",
  mode: "setup", # or "payment"
  line_items: [
    { price_id: "price_123", quantity: 1 }
  ]
)

session = client.retrieve_checkout_session(session["id"])
session["secure_token"]
```

### Payment methods

```ruby
pm = client.retrieve_payment_method("pm_123")
pm = client.update_payment_method("pm_123", { metadata: { label: "primary" } })
client.detach_payment_method("pm_123") # DELETE
```

### Subscriptions

```ruby
subscription = client.create_subscription(
  customer_id: "cus_123",
  currency: "usd",
  billing_interval: "month",
  billing_interval_count: 1,
  collection_method: "charge_automatically",
  period_start: Time.now.utc.iso8601,
  items: [
    { price_id: "price_plan", quantity: 1 },
    { price_id: "price_bracket", quantity: 1 }
  ],
  default_payment_method_id: "pm_123",
  trial_start: Time.now.utc.iso8601,
  trial_end: (Time.now + 30 * 24 * 60 * 60).utc.iso8601
)

subscription = client.retrieve_subscription("sub_123")
subscription = client.update_subscription("sub_123", metadata: { account_id: "42" })

# Line items + proration (not accepted on base PATCH /subscriptions/{id})
client.update_subscription_items("sub_123",
  proration_behavior: "always_invoice",
  items: [
    { id: "si_plan", price_id: "price_plan", quantity: 2 }
  ]
)

client.cancel_subscription("sub_123")
client.pause_subscription("sub_123", pause_behavior: "pause_immediately")
client.resume_subscription("sub_123")
client.renew_subscription("sub_123")

client.reschedule_billing("sub_123",
  next_billing_date: (Time.now + 7 * 24 * 60 * 60).utc.iso8601,
  create_proration: false,
  is_preview: false
)

client.change_plan("sub_123",
  reason: "Billing interval change to year",
  proration_behavior: "always_invoice",
  pay_before_change: false,
  effective_at: "immediate",
  items: [
    { action: "update", subscription_item_id: "si_plan", new_price_id: "price_yearly", quantity: 1 }
  ]
)

subscriptions = client.list_subscriptions(customer_id: "cus_123")
# => Array of subscription hashes (auto-paginated)
```

#### Change requests (advanced)

```ruby
request = client.create_change_request("sub_123", {})
active  = client.active_change_request("sub_123")
client.add_change_request_changes("sub_123", request["id"], { ... })
client.preview_change_request("sub_123", request["id"])
client.apply_change_request("sub_123", request["id"])
client.cancel_change_request("sub_123", request["id"])
```

### Invoices

```ruby
invoice = client.create_invoice(
  customer_id: "cus_123",
  invoice_type: "one_off",
  status: "draft",
  collection_method: "charge_automatically",
  currency: "usd",
  items: [
    { name: "Hardware", quantity: 1, unit_amount: 5000 }
  ]
)

invoice = client.finalize_invoice(invoice["id"])
result  = client.pay_invoice(invoice["id"], payment_method_id: "pm_123")
# POST /invoices/{id}/collect

invoice = client.retrieve_invoice("inv_123")
pdf     = client.retrieve_invoice_pdf("inv_123")

client.void_invoice("inv_123")
client.mark_invoice_uncollectible("inv_123")

# Sweep floating (pending) invoice items into standalone invoice(s)
result = client.bill_pending_items(
  {
    customer_id: "cus_123",
    subscription_id: "sub_123"
  },
  idempotency_key: "sms-overage-42-item_1" # pass a stable key for safe retries
)
```

### Invoice items

```ruby
item = client.create_invoice_item(
  customer_id: "cus_123",
  subscription_id: "sub_123",
  name: "SMS Sends",
  quantity: 100,
  amount: 2500,
  unit_amount: 25
)

item = client.retrieve_invoice_item(item["id"])
item = client.update_invoice_item(item["id"], quantity: 150, amount: 3750, unit_amount: 25)
```

### Payment intents

Create/retrieve only. There is no supported standalone “confirm and charge”
flow in this gem — collect payment by paying an invoice (`pay_invoice` / `/collect`).

```ruby
intent = client.create_payment_intent(...)
intent = client.retrieve_payment_intent("pi_123")
```

### Credits

```ruby
client.create_balance_transaction(
  "cus_123",
  amount_atom: -500,
  currency: "usd"
)
```

### Catalog

```ruby
products = client.list_products
prices   = client.list_prices
price    = client.retrieve_price("price_123", expand: ["tiers"])
price    = client.create_price(
  product_id: "prod_123",
  currency: "usd",
  recurring_interval: "month",
  billing_scheme: "per_unit",
  tier_amount_info: { mode: "flat", amount_atoms: [1000] }
)
```

## List pagination

List helpers (`list_subscriptions`, `list_products`, `list_prices`) auto-paginate
PaymentKit’s offset/limit envelope:

```json
{ "items": [...], "total": 150, "has_more": true }
```

and return a flat Ruby `Array` of item hashes.

```ruby
products = client.list_products(limit: 50)
products.each { |product| puts product["id"] }
```

## Webhooks

Verify the `X-Webhook-Signature` header (`sha256=<hex>` HMAC-SHA256 of the **raw**
request body) before processing events.

```ruby
# Rails example — use the raw body, not a re-serialized JSON string
payload   = request.body.read
signature = request.headers["X-Webhook-Signature"]

begin
  event = client.verify_webhook(payload, signature)
  # event => { "id" => "...", "type" => "invoice.paid", ... }
rescue PaymentKit::AuthenticationError => e
  # missing/invalid signature or missing signing_secret
  render plain: e.message, status: :unauthorized and return
end
```

You can pass the secret per call:

```ruby
event = client.verify_webhook(payload, signature, secret: ENV.fetch("PAYMENT_KIT_SIGNING_SECRET"))
```

Or configure it globally / on the client as `signing_secret`.

## Error handling

All errors inherit from `PaymentKit::Error` and may expose:

- `status` — HTTP status
- `body` — raw response body
- `request_id` — from RFC 7807 payloads when present

| Exception | Typical cause |
|-----------|----------------|
| `PaymentKit::AuthenticationError` | Missing/invalid key, HTTP 401/403, bad webhook signature |
| `PaymentKit::InvalidRequestError` | Missing `account_id`, HTTP 400/404/422 |
| `PaymentKit::RateLimitError` | HTTP 429 |
| `PaymentKit::APIError` | Other HTTP errors (including exhausted 5xx retries) |
| `PaymentKit::APIConnectionError` | Timeouts, connection refused/reset, DNS failures |

```ruby
begin
  client.create_subscription(params)
rescue PaymentKit::InvalidRequestError => e
  warn "Bad request (#{e.status}): #{e.message}"
  warn "request_id=#{e.request_id}"
rescue PaymentKit::APIConnectionError => e
  warn "Network problem: #{e.message}"
rescue PaymentKit::Error => e
  warn "PaymentKit error: #{e.message}"
end
```

API errors follow [RFC 7807](https://datatracker.ietf.org/doc/html/rfc7807) problem
details (`title`, `detail`, `request_id`). Validation `detail` arrays are flattened
into readable field messages.

## Idempotency

- Every `POST` automatically sends an `Idempotency-Key` header (random UUID).
- For operations that must not double-bill on retry (especially
  `bill_pending_items`), pass your own stable key:

```ruby
client.bill_pending_items(params, idempotency_key: "dispatch-#{user_id}-#{timestamp}")
```

## Testing

Point the client at a stub base URL and stub `transport` (or use WebMock against
the resolved host):

```ruby
client = PaymentKit::Client.new(
  secret_key: "st_test",
  base_url: "https://api.test/acc"
)

# Example: inject responses by stubbing the private transport seam in unit tests
allow(client).to receive(:transport).and_return(fake_response)
```

In RSpec suites, call `PaymentKit.reset_configuration!` between examples that
mutate global config.

## Development

```bash
bin/setup
bundle exec rspec
bundle exec rubocop
bundle exec rake
```

Interactive console:

```bash
bin/console
```

## Documentation

- API & guides: https://docs.paymentkit.com
- Changelog: [CHANGELOG.md](CHANGELOG.md)

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
