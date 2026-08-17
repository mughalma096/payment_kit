# Stripe Ruby Gem 19.5.0 — Architecture & Implementation Review

**Document type:** Senior architect / code-review analysis  
**Scope:** Installed package at this workspace (`stripe-19.5.0`)  
**Upstream source:** https://github.com/stripe/stripe-ruby  
**Analysis date:** 2026-08-16  
**Code modified during analysis:** No  

---

## 0. Evidence legend (required by review rules)

| Label | Meaning |
|-------|---------|
| **Confirmed** | Observed directly in this package’s source |
| **Inferred** | Reasonable conclusion from structure/comments/gemspec metadata; not proven by local tests |
| **Potential issue** | Risk, smell, or edge case; not proven as a production bug |

This workspace is the **published gem runtime artifact** (`lib/`, `exe/`, `rbi/`). It does **not** include `test/`, `spec/`, `Rakefile`, CI configs, or OpenAPI generators. Claims about test coverage therefore refer to **absence here** and **inferred** presence upstream.

---

## 1. What this software is

**Confirmed:** `stripe` 19.5.0 is a Ruby client library for Stripe’s HTTP APIs (MIT, Ruby ≥ 2.7). It is **not** a web application: there are no MVC controllers, no ORM, and no local database layer.

| Concern (app vocabulary) | Equivalent in this gem |
|--------------------------|------------------------|
| Entry point | `require "stripe"` → `lib/stripe.rb`; CLI `exe/stripe-console` |
| Controllers | `*Service` methods (and legacy `APIOperations` on resources) |
| Models | `APIResource` / `StripeObject` subclasses under `lib/stripe/resources/` |
| Persistence | Remote Stripe API via `APIRequestor` + `ConnectionManager` |
| Config | `Stripe` module globals + `StripeConfiguration` + per-`StripeClient` config |
| Build/deploy | Not present in installed gem; gemspec metadata points to GitHub |

**Counts (Confirmed):** ~1040 Ruby files under `lib/`; ~162 resources; ~193 services; ~619 param classes; gem `VERSION = "19.5.0"`; pinned API version `ApiVersion::CURRENT = "2026-07-29.dahlia"`.

**Runtime dependencies (Confirmed from gemspec):** `bigdecimal`, `logger`. Transport uses stdlib `net/http`, `openssl`, `json`, `uri`, `cgi`, `socket`.

---

## 2. Package layout

```
stripe-19.5.0/
├── exe/stripe-console          # IRB with gem loaded
├── lib/
│   ├── stripe.rb               # Boot + Stripe module facade
│   ├── data/ca-certificates.crt
│   └── stripe/
│       ├── api_requestor.rb    # HTTP orchestration (~1143 LOC)
│       ├── connection_manager.rb
│       ├── stripe_client.rb
│       ├── stripe_configuration.rb
│       ├── stripe_service.rb
│       ├── stripe_object.rb    # (~692 LOC)
│       ├── api_resource.rb
│       ├── api_operations/     # Create, Delete, List, Save, Search, …
│       ├── resources/          # Generated + nested namespaces
│       ├── services/           # Generated service tree
│       ├── params/             # Typed request DTOs
│       ├── events/             # Thin event notification types
│       ├── webhook.rb
│       ├── oauth.rb
│       ├── util.rb             # (~490 LOC helpers)
│       ├── errors.rb
│       ├── instrumentation.rb
│       ├── railtie.rb
│       └── …
└── rbi/                        # Sorbet stubs (not runtime)
```

**Confirmed:** Large portions of `resources/`, `services/`, `params/`, `object_types.rb`, and `api_version.rb` are marked `# File generated from our OpenAPI spec`.

---

## 3. Class structure and connections

### 3.1 Core inheritance (Confirmed)

```text
StandardError
└── Stripe::StripeError
    ├── AuthenticationError
    ├── APIConnectionError
    ├── APIError
    ├── CardError
    ├── IdempotencyError
    ├── InvalidRequestError
    ├── PermissionError
    ├── RateLimitError          # NOTE: also re-opened later in generated section
    ├── SignatureVerificationError
    ├── TemporarySessionExpiredError
    └── OAuth::*Error hierarchy

Stripe::StripeObject
├── Stripe::APIResource
│   ├── Stripe::Customer, Charge, PaymentIntent, … (v1 resources)
│   ├── Stripe::SingletonAPIResource  (e.g. Balance-style singletons)
│   └── Stripe::V2::Core::Event (and other v2 resources; limited self-HTTP)
├── Stripe::ListObject
├── Stripe::SearchResultObject
└── Stripe::V2::ListObject

Stripe::StripeService
├── Stripe::V1Services          (aggregator)
├── Stripe::V2Services          (aggregator)
├── Stripe::CustomerService, …
└── Stripe::V2::*Service
```

### 3.2 Connection diagram (Confirmed)

```mermaid
flowchart TB
  subgraph Entry
    Boot["lib/stripe.rb"]
    Console["exe/stripe-console"]
    Client["StripeClient"]
    Legacy["Stripe::Customer.create etc."]
  end

  subgraph Facade
    Config["StripeConfiguration"]
    Global["Stripe.* globals"]
    V1["V1Services"]
    V2["V2Services"]
    Svc["*Service"]
    Ops["APIOperations::*"]
    Res["APIResource / resources"]
  end

  subgraph Transport
    Req["APIRequestor"]
    CM["ConnectionManager"]
    HTTP["Net::HTTP + TLS"]
  end

  subgraph Model
    Util["Util.convert_to_stripe_object*"]
    OT["ObjectTypes"]
    SO["StripeObject tree"]
  end

  Boot --> Global
  Boot --> Config
  Console --> Boot
  Client --> Config
  Client --> Req
  Client --> V1
  Client --> V2
  V1 --> Svc
  V2 --> Svc
  Svc --> Req
  Legacy --> Ops
  Ops --> Req
  Res --> Ops
  Res --> Req
  Global --> Config
  Req --> CM
  CM --> HTTP
  Req --> Util
  Util --> OT
  OT --> SO
```

### 3.3 Dual public APIs (Confirmed)

| Style | Entry | Path to HTTP |
|-------|-------|--------------|
| **Legacy resource** | `Stripe::Customer.create(params, opts)` | `APIOperations::Create` → `APIRequestor.active_requestor` (usually default from `Stripe.config`) |
| **Service client** | `Stripe::StripeClient.new(key).v1.customers.create(...)` | `CustomerService` → `StripeService#request` → client-owned `APIRequestor` |
| **OAuth** | `Stripe::OAuth.*` **or** `client.v1.oauth.*` | Connect base (`:connect`) |
| **Webhook v1** | `Stripe::Webhook.construct_event` | No HTTP (verify + parse) |
| **Webhook v2** | `client.parse_event_notification` | Verify + parse; optional later `raw_request` |

**Inferred:** Services + `StripeClient` are the forward-looking surface; resource class methods remain for compatibility and DX familiarity.

---

## 4. Major modules — responsibility, interface, dependencies, rationale

### 4.1 `Stripe` module (`lib/stripe.rb`)

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Boot require graph; global config facade; `eager_load!`; `set_app_info` |
| **Public interface** | `api_key`, `api_version`, bases, timeouts, proxy, TLS, logger, retries, telemetry, `client_id`, `eager_load!`, `app_info` / `set_app_info` |
| **Dependencies** | `StripeConfiguration`, autoload lists, optional `Railtie` |
| **Why** | Single `require "stripe"`; familiar globals for scripts/Rails |
| **Side effects** | Sets `@config`; may set `log_level` from `ENV["STRIPE_LOG"]`; no network at boot (**Confirmed**) |

### 4.2 `StripeConfiguration`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Settings object (key, version, bases, timeouts, retries, CA, proxy, telemetry) |
| **Public interface** | `setup`, `client_init`, `reverse_duplicate_merge`, accessors, `base_addresses` |
| **Dependencies** | `ApiVersion::CURRENT`, `DEFAULT_CA_BUNDLE_PATH`, default bases |
| **Why** | Share defaults between global and per-client configs without duplication |
| **SoC** | Clean (**Confirmed**) |

### 4.3 `StripeClient`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Instance-scoped API entry; owns requestor; exposes `v1`/`v2`; v2 thin webhook parse; `raw_request` / `deserialize` |
| **Public interface** | `initialize(api_key, ...)`, `#v1`, `#v2`, `#raw_request`, `#deserialize`, `#parse_event_notification*` |
| **Dependencies** | `StripeConfiguration`, `APIRequestor`, `V1Services`, `V2Services`, `Webhook::Signature`, `Util`, `events/*` |
| **Why** | Multi-key / multi-account safety; OpenAPI-shaped navigation |
| **Side effects** | Eagerly constructs large service trees in memory (**Confirmed**); network only on subsequent calls |

### 4.4 `APIRequestor` (~1143 LOC)

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Merge config/opts; encode query/body; headers; execute with retries; map errors; deserialize; thread-local active requestor; telemetry metrics queue; connection-manager GC coordination |
| **Public interface** | `execute_request`, `execute_request_stream`, `execute_request_initialize_from`, `interpret_response`, `active_requestor`, `default_requestor`, `clear_all_connection_managers`, retry helpers |
| **Dependencies** | `ConnectionManager`, `RequestOptions`, `Util`, `Instrumentation`, `StripeResponse`, `errors`, `MultipartEncoder` |
| **Why** | Single transport policy for resources and services |
| **SoC** | God-object tendency (**Potential issue** / architectural smell) |

### 4.5 `ConnectionManager`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Per-thread `Net::HTTP` connections; TLS; mutexed `execute_request` |
| **Public interface** | `connection_for`, `execute_request`, `clear` |
| **Dependencies** | stdlib HTTP/TLS; config timeouts/proxy/CA |
| **Why** | Keep-alive + thread safety |
| **SoC** | Clean transport adapter (**Confirmed**) |

### 4.6 `StripeService` + `services/*`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Thin command layer: map Ruby methods → HTTP method/path/base |
| **Public interface** | e.g. `CustomerService#create/list/retrieve/update/delete/search` + nested services; `V1Services` / `V2Services` |
| **Dependencies** | `@requestor` (`APIRequestor`), `RequestOptions` |
| **Why** | Generated OpenAPI alignment; required for v2 (resources cannot self-retrieve) |
| **Encoding note** | v1 bodies typically `application/x-www-form-urlencoded`; v2 bodies JSON (**Confirmed** in `encode_body`) |

### 4.7 `APIResource` + `resources/*` + `APIOperations::*`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Typed API entities; URL helpers; retrieve/refresh; CRUD mixins; nested resources; `custom_method` |
| **Public interface** | Class CRUD/search/retrieve; instance `refresh` / deprecated `save`; attribute readers |
| **Dependencies** | `StripeObject`, `APIOperations`, `APIRequestor.active_requestor` |
| **Why** | Historical ActiveRecord-like DX |
| **SoC** | Model + HTTP gateway (**Confirmed** design choice / SoC blur) |

### 4.8 `StripeObject`, `ListObject`, `SearchResultObject`, `V2::ListObject`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Hash-like payload wrapper; serialization (incl. additive `metadata`); pagination containers |
| **Public interface** | `[]`/`[]=`/`to_hash`/`serialize_params`/`construct_from`; list auto-paging helpers |
| **Dependencies** | `Util`; `ListObject` also includes `APIOperations::List/Create/Request` |
| **Why** | Ergonomic objects from JSON |
| **SoC** | `ListObject` both DTO and request issuer (**Confirmed**) |

### 4.9 `params/*` + `RequestParams`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Optional typed request builders; `#to_h` for wire |
| **Public interface** | Hundreds of `*Params` classes accepted alongside `Hash` |
| **Dependencies** | Minimal |
| **Why** | IDE/Sorbet-friendly inputs |
| **SoC** | Clean (**Confirmed**) |

### 4.10 `Util`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Param encode/flatten; object conversion; logging; `secure_compare`; `custom_method` metaprogramming; opts/id normalization; api_mode detection |
| **Public interface** | Large set of class methods |
| **Dependencies** | `ObjectTypes`, `EventTypes`, logger config, `APIResource` (for `objects_to_ids`) |
| **Why** | Shared toolbox / avoid circular requires |
| **SoC** | Kitchen sink (**Potential issue**) |

### 4.11 `Webhook` + `events/*`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | HMAC signature verify; v1 `Event` construction; cloud envelope unwrap; v2 thin notifications |
| **Public interface** | `construct_event*`, `Signature.verify_header` / `compute_signature` / `generate_header`; notification classes + `fetch_related_object` |
| **Dependencies** | OpenSSL HMAC; `Event`; `Util.secure_compare`; notifications hold `StripeClient` |
| **Why** | Distinct security boundary for inbound webhooks |

### 4.12 `OAuth` + `OAuthService`

| Aspect | Detail |
|--------|--------|
| **Responsibility** | Authorize URL; token; deauthorize against Connect |
| **Public interface** | Module methods **and** mirrored service methods |
| **Dependencies** | Request path to `:connect` base; `client_id` / `client_secret` rules |
| **Why** | Connect differs from main API base |
| **Duplication** | Legacy module + service (**Confirmed**) |

### 4.13 Supporting modules

| Module | Role |
|--------|------|
| `errors.rb` / `error_object.rb` | Exception hierarchy + JSON error object |
| `instrumentation.rb` | `request_begin` / `request_end` subscribers |
| `stripe_response.rb` | Wrap Net::HTTP response / headers |
| `request_options.rb` | Per-request option extract/merge/persist |
| `multipart_encoder.rb` | File upload bodies |
| `object_types.rb` / `event_types.rb` | Deserialization registries |
| `railtie.rb` | Register eager-load namespace |
| `rbi/` | Sorbet stubs for consumers |

---

## 5. Execution flows (implementation working)

### 5.1 Boot (Confirmed)

1. `require "stripe"` loads `lib/stripe.rb`.
2. Requires stdlib + core stripe files (errors, requestor, client, object base, webhook, config, …).
3. Requires `resources.rb` / `services.rb` / `params.rb` which **autoload** constants (lazy).
4. Optionally loads `Railtie` if Rails is present.
5. Initializes `@config = StripeConfiguration.setup`.
6. Sets log level from `ENV["STRIPE_LOG"]` if present.
7. **No network I/O.**

`Stripe.eager_load!` requires all `RESOURCE_FILES + SERVICE_FILES + PARAM_FILES` (fork-safety).

### 5.2 Shared HTTP spine (Confirmed)

Used by nearly all mutating/network operations:

```text
execute_request
  → execute_request_internal   # merge opts, encode, headers, URL
  → execute_request_with_rescues  # log, instrument, retry, errors, telemetry
      → ConnectionManager#execute_request  # Net::HTTP
  → interpret_response         # StripeResponse
  → Util.convert_to_stripe_object_with_params
```

**Inputs:** HTTP method, path, `base_address` (`:api` / `:connect` / `:files` / `:meter_events`), params, opts, usage tags.  
**Outputs:** `StripeObject` subclass / list / search result, or raised `StripeError`.  
**Side effects:** Network; logs; instrumentation; retries; telemetry queue; thread-local connection managers.

### 5.3 Legacy create example (Confirmed)

```text
Stripe::Customer.create(params, opts)
  → APIOperations::Create#create
  → request_stripe_object(:post, Customer.resource_url, …)
  → APIOperations::Request.execute_resource_request
  → APIRequestor.active_requestor.execute_request
  → [HTTP spine]
  → Stripe::Customer
```

`resource_url` for standard resources: `/v1/#{object_name}s` (with `.` → `/` for namespaced names).

### 5.4 Service client create example (Confirmed)

```text
StripeClient.new(api_key)
  → StripeConfiguration.client_init
  → APIRequestor.new(config)
  → V1Services.new(requestor) / V2Services.new(requestor)

client.v1.customers.create(params, opts)
  → CustomerService#create
  → StripeService#request(..., usage: ["stripe_client"])
  → APIRequestor#execute_request
  → [HTTP spine]
```

### 5.5 Retrieve / refresh (Confirmed)

```text
APIResource.retrieve(id, opts)
  → new(id); stash @retrieve_opts; #refresh
  → execute_request_initialize_from(:get, …)
  → may mutate same instance via initialize_from if object name matches
```

V2 resources raise `NotImplementedError` for class-level retrieve/refresh on the resource (**Confirmed** in `api_resource.rb`); use `StripeClient` instead.

### 5.6 Webhooks (Confirmed)

**v1 snapshot:**

```text
Webhook.construct_event(payload, sig_header, secret)
  → Signature.verify_header (HMAC-SHA256, tolerance default 300s)
  → JSON.parse → Event.construct_from(..., APIRequestor.active_requestor)
```

**v2 thin:**

```text
client.parse_event_notification(...)
  → Signature.verify_header
  → build_event_notification
  → Util.event_notification_classes[type] or UnknownEventNotification
```

Optional `fetch_related_object` performs a follow-up GET via `raw_request` (**Confirmed** on generated event notification classes).

### 5.7 OAuth (Confirmed)

- `authorize_url`: pure string build against connect base (no HTTP).
- `token` / `deauthorize`: POST to `/oauth/token` or `/oauth/deauthorize` on `:connect`; may set `opts[:api_key]` from `client_secret`.

---

## 6. Error handling and edge cases

### 6.1 Confirmed behavior

| Case | Behavior |
|------|----------|
| Missing API key | `AuthenticationError` from requestor or client initializer |
| API key with whitespace | `AuthenticationError` |
| HTTP status ≥ 400 | `handle_error_response` → typed error; attaches `StripeResponse` |
| Non-JSON error body | `general_api_error` |
| OAuth string `error` field | `specific_oauth_error` → `OAuth::*` errors |
| v1 vs v2 API errors | Separate mappers (`specific_api_error` / `specific_v2_api_error`) |
| Retries | `should_retry?` + `sleep_time`; default `max_network_retries = 2` |
| Webhook bad signature / stale timestamp | `SignatureVerificationError` |
| Wrong webhook payload type (v1 vs v2) | `ArgumentError` with guidance |
| Nested `APIRequestor#request` | Raises (cannot nest) |
| `stripe-notice` response header | `warn` to stderr |

### 6.2 Potential issues / smells

1. **`RateLimitError` defined twice** in `errors.rb` (hand-written around line 100 and again in generated section ~165). Second definition is redundant (**Confirmed** in source). Behavior is still a single class; risk is confusion for readers/generators.

2. **`Webhook::Signature.verify_header`** uses a broad `rescue StandardError` when parsing headers (**Confirmed** comment acknowledges this may swallow unexpected errors).

3. **Global `Stripe.api_key` default path** can hide which credential is used in multi-tenant apps (**Potential issue** for application architecture; mitigated by `StripeClient`).

4. **Deprecated `save` / `APIRequestor#request`** still present with `Gem::Deprecate` (**Confirmed**).

5. **Additive metadata serialization** is subtle (empty-string clears); misuse can surprise callers (**Inferred** from extensive comments in `stripe_object.rb`).

---

## 7. Coupling, duplication, hidden side effects, boundary violations

### 7.1 Coupling (Confirmed)

| Coupling | From → To | Nature |
|----------|-----------|--------|
| Resources → HTTP | `APIResource` → `APIRequestor.active_requestor` | Process/thread default requestor |
| Objects → requestor | `StripeObject` stores `@requestor` / `@opts` | Enables follow-up calls from DTOs |
| Client → full service tree | `V1Services#initialize` | Eager construction |
| Requestor → many concerns | Encoding, retry, log, telemetry, GC | Internal monolith |
| Util → registries | Conversion depends on `ObjectTypes`/`EventTypes` | Central but wide |

### 7.2 Duplication (Confirmed)

- Resource CRUD mixins **and** `*Service` methods for the same REST operations.
- `Stripe::OAuth` **and** `OAuthService`.
- v1 webhook entry on `Webhook` vs v2 on `StripeClient`.

### 7.3 Hidden side effects (Confirmed)

- Network I/O behind `refresh`, deprecated `save`, list pagination helpers, `fetch_related_object`.
- Telemetry metrics enqueued when `enable_telemetry?`.
- Connection managers created/GC’d per thread.
- `warn` on notices / misplaced opts-in-params.
- Autoload on first constant reference (load-time side effect).

### 7.4 Boundary violations / SoC (summary)

| Severity | Issue |
|----------|-------|
| High | `APIRequestor` god object |
| High | ActiveRecord-style resources (DTO + client) |
| High | `Util` kitchen sink |
| Medium | Dual public APIs; duplicated OAuth; webhook entry split; `ListObject` issues requests; global mutable config |

**Well-separated (Confirmed):** `StripeConfiguration`, `ConnectionManager`, `StripeService` subclasses, `params/*`, error class hierarchy, CA bundle data file.

---

## 8. Test coverage

| Finding | Label |
|---------|-------|
| No `test/`, `spec/`, or CI configs in this installed gem directory | **Confirmed** |
| Upstream repository `stripe/stripe-ruby` hosts development tests (gemspec `source_code_uri`) | **Inferred** |
| Local verification of behavior against a test suite **cannot** be done from this workspace alone | **Confirmed** |

**Review implication:** Do not assume untested edge cases are covered; verify against upstream tests before changing transport, webhook crypto, or serialization.

---

## 9. Configuration & external endpoints (Confirmed)

| Constant / key | Default | Use |
|----------------|---------|-----|
| `DEFAULT_API_BASE` | `https://api.stripe.com` | Main REST |
| `DEFAULT_CONNECT_BASE` | `https://connect.stripe.com` | OAuth |
| `DEFAULT_UPLOAD_BASE` | `https://files.stripe.com` | Files |
| `DEFAULT_METER_EVENTS_BASE` | `https://meter-events.stripe.com` | Meter stream |
| `ApiVersion::CURRENT` | `2026-07-29.dahlia` | Default Stripe-Version |
| CA bundle | `lib/data/ca-certificates.crt` | TLS verify |

User-configurable globals include api_key, api_version, stripe_account, bases, timeouts, proxy, verify_ssl_certs, ca_bundle_path, log_level, logger, max_network_retries, enable_telemetry, client_id.

---

## 10. Codegen vs hand-maintained (Confirmed / Inferred)

| Generated (headers say OpenAPI) | Hand-maintained (Inferred from lack of codegen markers / comments) |
|---------------------------------|---------------------------------------------------------------------|
| Most `resources/*`, `services/*`, `params/*` | `api_requestor`, `connection_manager`, `stripe_object`, `webhook`, `oauth`, `util`, `instrumentation`, `railtie`, `stripe-console` |
| `object_types` sections, `api_version` | Error core types (partially; some generated append) |
| Many `events/*` | `StripeClient` orchestration glue |

**Implication:** Prefer fixing transport/crypto in hand-maintained files; avoid hand-editing huge generated trees—regenerate upstream.

---

## 11. Proposed refactors (analysis only — not implemented)

Per review rules: prefer existing patterns; list affected files and risks. **Do not implement unless explicitly requested.**

### 11.1 Prefer `StripeClient` + services in application code

| | |
|--|--|
| **Why better** | Explicit credentials; clearer HTTP boundary; aligns with v2; avoids global key races |
| **Affected files** | Application code only (not gem), unless deprecating resource class methods in a major version |
| **Risks** | Breaking change for apps using `Stripe::Customer.create`; dual docs during migration |

### 11.2 Split `APIRequestor` into focused collaborators

| | |
|--|--|
| **Why better** | Isolates retry policy, error mapping, encoding, telemetry for testing |
| **Affected files** | `api_requestor.rb`, possibly new files under `lib/stripe/http/`; call sites in services/resources unchanged if facade preserved |
| **Risks** | High regression risk in retries/error mapping; needs upstream test suite |

### 11.3 Narrow `Util` into named helpers

| | |
|--|--|
| **Why better** | Clear ownership (Encode, Log, Convert, Crypto) |
| **Affected files** | `util.rb` + every require/call site across gem |
| **Risks** | Wide churn; little user-facing benefit if APIs stay private |

### 11.4 Deduplicate OAuth module vs `OAuthService`

| | |
|--|--|
| **Why better** | Single implementation |
| **Affected files** | `oauth.rb`, `services/oauth_service.rb`, docs |
| **Risks** | Behavioral drift if one path had subtle differences; compatibility wrappers needed |

### 11.5 Unify webhook entry

| | |
|--|--|
| **Why better** | One security/parsing facade for v1+v2 |
| **Affected files** | `webhook.rb`, `stripe_client.rb`, event notification types |
| **Risks** | API design change; easy to break envelope unwrapping |

### 11.6 Remove redundant `RateLimitError` redefinition

| | |
|--|--|
| **Why better** | Cleaner generated/hand merge |
| **Affected files** | `errors.rb` + OpenAPI generator templates upstream |
| **Risks** | Low if purely duplicate |

**Recommendation:** For consumers of this installed gem, **do not patch the gem in place**. Contribute or upgrade via upstream `stripe-ruby`. For application architecture, adopt `StripeClient` without modifying the gem.

---

## 12. Class–connection quick reference

```text
Stripe (module)
  ├── StripeConfiguration (@config)
  ├── StripeClient
  │     ├── APIRequestor
  │     │     └── ConnectionManager → Net::HTTP
  │     ├── V1Services → *Service → APIRequestor
  │     └── V2Services → V2::*Service → APIRequestor
  ├── APIResource < StripeObject
  │     └── APIOperations → APIRequestor.active_requestor
  ├── ObjectTypes / EventTypes → Util.convert_*
  ├── Webhook::Signature
  ├── OAuth → APIOperations (connect)
  ├── Instrumentation ← APIRequestor hooks
  └── errors::* ← APIRequestor#handle_error_response
```

---

## 13. Review checklist (this package)

| Rule | Result |
|------|--------|
| Understand architecture | Client SDK with dual API surfaces + shared HTTP spine |
| Trace dependencies before judging functions | Done for major modules |
| Do not assume intended behavior | Boot/HTTP/webhook/OAuth verified in source; tests absent here |
| Identify execution flow | Sections 5.x |
| Distinguish confirmed / inferred / potential | Throughout |
| No code modified | Yes |
| Prefer existing patterns | Services + StripeClient preferred over new abstractions |
| Coupling / duplication / side effects / boundaries | Section 7 |
| Error handling / edge cases | Section 6 |
| Test coverage | Not present in installed artifact |
| Why change would be better | Section 11 |
| Refactor files + risks | Section 11 |

---

## 14. Related analysis artifacts (Cursor canvases)

Interactive companions created during earlier analysis (outside the gem tree):

- Architecture map canvas  
- Execution flows canvas  
- Module responsibilities / SoC canvas  

These are IDE canvases under the Cursor project `canvases/` directory for this workspace; this markdown file is the durable written review.

---

*End of document.*
