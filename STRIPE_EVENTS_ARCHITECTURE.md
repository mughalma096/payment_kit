# StripeEvent Architecture Review

**Gem:** `stripe_event` 2.3.1  
**Scope:** Structure and architecture based on the shipped implementation only.

---

## 1. Architecture overview

StripeEvent is a thin Rails Engine that turns Stripe webhook HTTP requests into synchronous, in-process pub/sub via `ActiveSupport::Notifications`.

Responsibilities are split cleanly:

| Layer | Responsibility |
| --- | --- |
| HTTP / Rails Engine | Accept POST, verify Stripe signature(s), return HTTP status |
| Module API (`StripeEvent`) | Configure signing secrets, filters, and subscribers; instrument events |
| Notification backend | Match event types to callables and invoke them |

There is no persistence, queue, retry policy, or idempotency store inside the gem. Dispatch happens inside the webhook request. Application code owns handler correctness, durability, and duplicate handling.

Runtime dependencies (production): `activesupport` (≥ 3.1) and `stripe` (≥ 2.8, &lt; 6). Rails is a development dependency and is only required for the Engine/controller path.

---

## 2. Component / module map

```
stripe_event-2.3.1/
├── lib/
│   ├── stripe_event.rb              # Module API, Namespace, NotificationAdapter, errors, defaults
│   └── stripe_event/
│       ├── engine.rb                # Rails::Engine, isolate_namespace
│       └── version.rb
├── app/controllers/stripe_event/
│   └── webhook_controller.rb        # Signature verify → instrument → HTTP response
├── config/routes.rb                 # POST / → webhook#event
└── spec/
    ├── lib/stripe_event_spec.rb     # Subscribe / instrument / Namespace / Adapter
    ├── controllers/webhook_controller_spec.rb
    └── dummy/                       # Minimal Rails host for engine tests
```

### Module responsibilities

| Type | Role |
| --- | --- |
| `StripeEvent` (module singleton) | Configuration surface and orchestration: `configure`/`setup`, `subscribe`/`all`, `instrument`, `listening?`, signing-secret accessors |
| `StripeEvent::Namespace` | Prefixes event names (`stripe_event.<type>`) and builds prefix regexes for AS::Notifications |
| `StripeEvent::NotificationAdapter` | Adapts AS::Notifications’ multi-arg callback signature to a single `#call(event)` payload |
| `StripeEvent::Engine` | Isolated Rails Engine; loads routes + controller |
| `StripeEvent::WebhookController` | HTTP entrypoint; signature verification; calls `instrument` |
| `StripeEvent::Error` / `UnauthorizedError` | Error hierarchy; `UnauthorizedError` is defined but unused in this version |

### Relationships

- Controller → `Stripe::Webhook.construct_event` (Stripe gem) → `StripeEvent.instrument`
- `instrument` → `event_filter` → `backend.instrument` (`ActiveSupport::Notifications` by default)
- `subscribe` / `all` → `namespace.to_regexp` → `backend.subscribe` → wrapped by `adapter`

Configurable knobs (module attributes): `adapter`, `backend`, `namespace`, `event_filter`, `signing_secret(s)`.

---

## 3. Request and event lifecycle

```mermaid
sequenceDiagram
  participant Stripe as Stripe
  participant Ctrl as WebhookController
  participant StripeSDK as Stripe::Webhook
  participant SE as StripeEvent
  participant Filter as event_filter
  participant ASN as ActiveSupport::Notifications
  participant Sub as Subscriber (#call)

  Stripe->>Ctrl: POST (body + Stripe-Signature)
  Ctrl->>Ctrl: read body; collect signing secrets
  loop each signing secret
    Ctrl->>StripeSDK: construct_event(payload, signature, secret)
    alt verification succeeds
      StripeSDK-->>Ctrl: Stripe::Event
    else SignatureVerificationError and more secrets
      Ctrl->>Ctrl: try next secret
    else last secret fails
      Ctrl-->>Stripe: 400 Bad Request
    end
  end
  Ctrl->>SE: instrument(event)
  SE->>Filter: call(event)
  alt filter returns nil
    SE-->>Ctrl: no-op (still success path)
  else filter returns event
    SE->>ASN: instrument("stripe_event.<type>", event)
    ASN->>Sub: call(event) via NotificationAdapter
  end
  Ctrl-->>Stripe: 200 OK
```

### Step detail (code-backed)

1. **Route:** Engine mounts as a Rails Engine; `config/routes.rb` maps `POST` root to `webhook#event`.
2. **CSRF:** If `Rails.application.config.action_controller.default_protect_from_forgery` is set, the controller skips `verify_authenticity_token` (webhook POSTs are not session-authenticated).
3. **Verify:** `verified_event` reads `request.body`, header `Stripe-Signature`, and `StripeEvent.signing_secrets`. Missing secrets raise `Stripe::SignatureVerificationError` (treated as 400). Secrets are tried in order; first successful `construct_event` wins.
4. **Instrument:** `StripeEvent.instrument(event)` runs `event_filter.call(event)`. If the result is truthy, notifies under `stripe_event.<event.type>`.
5. **Dispatch:** Matching subscribers (exact type, prefix namespace, or `all`) receive the event synchronously via `#call`.
6. **Response:** On success (including filtered-out events), `head :ok`. Only `Stripe::SignatureVerificationError` is rescued in the controller and mapped to `400` with error logging.

**Not present in the gem:** async jobs, retry loops, dead-letter queues, event ID deduplication, or Stripe Event API re-fetch after verification.

---

## 4. Key dependencies and boundaries

```mermaid
flowchart LR
  subgraph Host["Host application"]
    Init["Initializer: secrets + subscribers"]
    Handlers["Handler objects / blocks"]
  end

  subgraph Gem["stripe_event"]
    WC["WebhookController"]
    API["StripeEvent module"]
    NA["NotificationAdapter"]
    NS["Namespace"]
  end

  subgraph External["External libraries"]
    Stripe["stripe gem"]
    AS["ActiveSupport::Notifications"]
    Rails["Rails::Engine / ActionController"]
  end

  Init --> API
  Handlers --> API
  WC --> Stripe
  WC --> API
  API --> AS
  API --> NA
  API --> NS
  WC -.-> Rails
```

| Boundary | What crosses it | What stays out |
| --- | --- | --- |
| Stripe SDK | Signature verification + `Stripe::Event` construction | Business rules |
| AS::Notifications | Fan-out to subscribers | HTTP status, secrets |
| Rails Engine | Mount path, controller, CSRF skip | Required for core `instrument`/`subscribe` |
| `event_filter` | Transform or drop events before notify | Must return event or `nil` |
| Host handlers | Domain side effects | Expected to be `#call`-able |

**Rails coupling:** Soft at the library boundary (`require "stripe_event/engine" if defined?(Rails)`). Hard for the HTTP path (`ActionController::Base`, Engine routes). Non-Rails hosts can require the module and call `instrument` themselves (as shown in the README Sinatra sample), but then own verification and HTTP semantics.

**Dependency constraint:** Gemspec pins `stripe` to `&lt; 6`; Appraisal matrix covers Rails/Stripe version combinations for CI.

---

## 5. Design patterns and extension points

| Pattern | Where | Purpose |
| --- | --- | --- |
| Pub/Sub over AS::Notifications | `subscribe` / `instrument` | Decouple event types from handlers without maintaining an event-type registry |
| Adapter | `NotificationAdapter` | Normalize notification callbacks to `#call(event)` |
| Strategy / callable filter | `event_filter` | Per-event transform, multi-account API key injection, or ignore (`nil`) |
| Prefix matching | `Namespace#to_regexp` | Subscribe to namespaces (`customer.card.`) or all (`nil` → `stripe_event.`) |
| Rails Engine isolation | `isolate_namespace` | Encapsulate controller/routes under `StripeEvent` |
| Configuration DSL | `configure` / `setup` | Yields module (arity &gt; 0) or `instance_eval` (arity 0) |

### Extension points (supported by code)

1. **`subscribe(name, callable)` / block** — type or prefix.
2. **`all(callable)`** — every namespaced event.
3. **`event_filter=`** — `#call(event)` returning event or `nil`.
4. **`signing_secret=` / `signing_secrets=`** — one or many webhook secrets (aliases).
5. **`adapter=` / `backend=` / `namespace=`** — replaceable plumbing (defaults set at load time; not prominently documented in README).
6. **Mount path** — host chooses Engine mount URL.
7. **Non-Rails entry** — call `StripeEvent.instrument` after custom verification.

---

## 6. Strengths

- **Minimal surface area:** Core logic fits in one module file plus a small controller; easy to reason about.
- **Clear separation:** Verification (controller + Stripe SDK) vs dispatch (module + notifications).
- **Flexible handlers:** Blocks or any `#call` object; namespace and catch-all subscriptions without an event enum.
- **Security baseline (v2+):** Signature verification is mandatory for the Engine path; multiple secrets supported for Account + Connect style setups.
- **Filter hook:** `event_filter` covers Connect multi-key and “ignore this event” without forking the gem.
- **Test isolation:** Spec helper swaps the AS::Notifications notifier per example and restores signing secrets / `event_filter`.
- **Framework optionality for core API:** Engine load is gated on `Rails`; production deps do not include Rails.

---

## 7. Architectural concerns / risks

1. **Synchronous dispatch in the request:** Subscriber work runs before `200 OK`. Slow or failing handlers delay/fail the webhook response. Stripe’s retry behavior then depends on non-2xx responses from the host—**the gem does not implement retries**.
2. **No idempotency:** Duplicate deliveries are not detected. Re-delivery after a partial success (handler A done, handler B raises) can re-run earlier subscribers. Application must dedupe (e.g. by `event.id`).
3. **Failure boundary is coarse:** Controller rescues only `Stripe::SignatureVerificationError`. Any other exception (including subscriber `Stripe::StripeError`, which specs assert bubbles) propagates as a 500-class failure. There is no per-subscriber error isolation.
4. **`UnauthorizedError` is dead code:** Defined on the module, never raised or rescued after removal of basic-auth (`authentication_secret`) in 2.0.0.
5. **Secret-missing check is awkward:** `secrets` uses `if StripeEvent.signing_secret` (first element). An empty array is falsy via `first`; `nil` secrets correctly fail closed with 400—but the condition is easy to misread vs checking `signing_secrets`.
6. **Global mutable configuration:** Module-level `attr_accessor` state is process-global. Fine for typical Rails boot, fragile for multi-tenant process models or test pollution if reset is forgotten (specs do reset).
7. **README non-Rails sample skips signatures:** Example posts JSON into `instrument` without `construct_event`, which diverges from the Engine’s security model.
8. **`listening?` vs subscribe matching:** `listening?` uses `backend.notifier.listening?(namespaced_name)` (exact/notifier semantics), while subscription uses regex prefixes. Behavior aligns for common cases but the two paths are not the same matching implementation.
9. **Adapter/backend swappability vs docs:** Attributes exist and are tested indirectly; replacing them is an implicit extension point with little guidance or contract tests.
10. **Stripe major-version ceiling:** `&lt; 6` in the gemspec will block upgrades until the gem is released for newer Stripe SDKs.

---

## 8. Recommended improvements

### High

| Recommendation | Rationale |
| --- | --- |
| Document (and optionally support) async/idempotent handling patterns | Biggest production risk sits outside the gem today; hosts need clear guidance that subscribers should enqueue work and dedupe by `event.id` |
| Isolate or document subscriber failure semantics | Today one raising subscriber fails the HTTP request and can cause Stripe retries of the whole event; make the contract explicit or offer opt-in per-subscriber rescue |
| Remove or use `UnauthorizedError` | Dead API surface from pre-2.0 auth |

### Medium

| Recommendation | Rationale |
| --- | --- |
| Unit-test `event_filter` on `StripeEvent.instrument` in `spec/lib` | Currently only covered via controller integration |
| Align non-Rails README with signature verification | Avoid implying unverified `instrument` of raw JSON is equivalent to the Engine path |
| Clarify `signing_secrets` empty/`nil` validation | Prefer an explicit presence check and a gem-level error message |
| Contract-test `adapter` / `backend` replacement | If kept public, define expected interfaces; if not, mark private |

### Low

| Recommendation | Rationale |
| --- | --- |
| Extract verification into a PORO usable without Rails | Reduces duplication for Sinatra/etc. and hardens the non-Rails path |
| Narrow CSRF conditional documentation | Behavior depends on Rails `default_protect_from_forgery`; worth a one-liner in architecture/README |
| Consider deprecating `setup` alias | Changelog already marked it deprecated; still present as alias of `configure` |

---

## 9. Testing architecture vs design

| Spec area | What it validates | Fit to design |
| --- | --- | --- |
| `spec/lib/stripe_event_spec.rb` | configure/setup, subscribe (block & callable), namespace prefixes, `all`, `listening?`, `Namespace`, `NotificationAdapter` | Matches the pub/sub core well |
| `spec/controllers/webhook_controller_spec.rb` | Missing/invalid/wrong secrets → 400; valid single/multi secrets → 200; subscriber invocation; `event_filter` → nil still 200; subscriber `Stripe::StripeError` bubbles | Matches HTTP + verify + instrument boundary |
| `spec/dummy` | Host Rails app mounting the Engine | Appropriate for Engine integration |
| Spec helper notifier swap | Isolates AS::Notifications between examples | Reflects global-backend design |

**Gaps relative to architecture:** no dedicated tests for custom `adapter`/`backend`/`namespace`; no tests asserting logging on signature failure; no idempotency/retry scenarios (correctly absent—feature does not exist); Appraisal/Travis matrix exercises dependency breadth rather than additional architectural layers.

---

## Summary

StripeEvent’s architecture is intentionally small: a signature-verifying Rails controller feeding a namespaced `ActiveSupport::Notifications` bus. Extension is via callables (`subscribe`, `all`, `event_filter`) rather than inheritance. Maintainability is high because of that thinness; the main architectural risks are **what the gem deliberately omits**—async execution, idempotency, and fine-grained failure isolation—which therefore become host responsibilities at the subscriber boundary.
