# frozen_string_literal: true

module PaymentKit
  module Resources
    # Subscription lifecycle, scheduling and change requests.
    module Subscriptions
      # POST /subscriptions — +customer_id+, +currency+, +billing_interval+,
      # +billing_interval_count+, +period_start+ and +collection_method+ are
      # required; +items+ is an Array of +price_id+/+quantity+ pairs.
      def create_subscription(params = nil, **) = post("/subscriptions", params, **)

      # GET /subscriptions/{id}
      def retrieve_subscription(id) = get("/subscriptions/#{id}")

      # GET /subscriptions — auto-paginated Array of subscriptions.
      def list_subscriptions(params = {}) = list("/subscriptions", params)

      # PATCH /subscriptions/{id} — subscription-level fields such as
      # +cancel_at_period_end+ and +metadata+. Line items are not accepted here;
      # use #update_subscription_items.
      def update_subscription(id, params = nil, **)
        patch("/subscriptions/#{id}", params, **)
      end

      # Add/update/remove items within the current billing interval. Charge-first:
      # payment is collected before the change applies, so pass a stable
      # +idempotency_key+. +proration_behavior+ is required by the API.
      def update_subscription_items(id, params = nil, **)
        patch("/subscriptions/#{id}/items", params, **)
      end

      # Immediate, irreversible cancellation. Accepts +refund_option+
      # (+none+, +full+, +prorated+, +cancel_unpaid+) and +is_preview+.
      def cancel_subscription(id, params = nil, **)
        post("/subscriptions/#{id}/cancel", params, **)
      end

      # Cancel on a specific date instead of immediately.
      def schedule_cancellation(id, params = nil, **)
        post("/subscriptions/#{id}/schedule-cancellation", params, **)
      end

      # Clears a cancellation previously scheduled by #schedule_cancellation.
      def cancel_scheduled_cancellation(id) = delete("/subscriptions/#{id}/scheduled-cancellation")

      # +pause_behavior+ (+pause_immediately+/+pause_at_end+) is required.
      def pause_subscription(id, params = nil, **)
        post("/subscriptions/#{id}/pause", params, **)
      end

      # Removes a pending +pause_at_end+ before it activates.
      def cancel_scheduled_pause(id) = delete("/subscriptions/#{id}/scheduled-pause")

      # Resumes a paused subscription. Whether billing re-anchors or catches up
      # is governed by the account's +resume_billing_behavior+ setting.
      def resume_subscription(id, params = nil, **)
        post("/subscriptions/#{id}/resume", params, **)
      end

      # Moves the next invoice date. Accepts +next_billing_date+,
      # +create_proration+ and +is_preview+.
      def reschedule_billing(id, params = nil, **)
        post("/subscriptions/#{id}/reschedule-billing", params, **)
      end

      # Forces a renewal cycle immediately.
      def renew_subscription(id, **) = post("/subscriptions/#{id}/renew", {}, **)

      # *Deprecated.* PaymentKit documents +change-plan+ as the legacy
      # single-call endpoint, planned for deprecation. Prefer the change-request
      # workflow (#create_change_request, #add_change_request_changes,
      # #preview_change_request, #apply_change_request) or the one-step
      # #apply_subscription_changes.
      def change_plan(subscription_id, params = nil, **)
        post("/subscriptions/#{subscription_id}/change-plan", params, **)
      end

      # Cancels a scheduled (period-end) plan change before it executes.
      def cancel_pending_change(id) = delete("/subscriptions/#{id}/pending-change")

      # --- Change requests ----------------------------------------------------

      # Opens a draft change request. Accepts +reason+ and +expires_in_hours+.
      #
      # Only one active (draft/ready) change request may exist per subscription;
      # creating a second raises ConflictError (HTTP 409).
      def create_change_request(subscription_id, params = nil, **)
        post("/subscriptions/#{subscription_id}/change-requests", params, **)
      end

      # GET /subscriptions/{id}/change-requests/{request_id}
      def retrieve_change_request(subscription_id, request_id)
        get("/subscriptions/#{subscription_id}/change-requests/#{request_id}")
      end

      # Returns +null+ when the subscription has no active change request.
      def active_change_request(subscription_id)
        get("/subscriptions/#{subscription_id}/change-requests/active")
      end

      # Appends +item_changes+, +coupon_changes+, +balance_changes+ and
      # +trial_behavior+ to a draft. Callable repeatedly; each call appends.
      # Adding changes to a +ready+ request reverts it to +draft+.
      def add_change_request_changes(subscription_id, request_id, params = nil, **)
        patch("/subscriptions/#{subscription_id}/change-requests/#{request_id}", params, **)
      end

      # Computes proration and moves the request to +ready+.
      def preview_change_request(subscription_id, request_id)
        post("/subscriptions/#{subscription_id}/change-requests/#{request_id}/preview", {})
      end

      # Charge-first execution: pass a stable +idempotency_key+.
      def apply_change_request(subscription_id, request_id, **)
        post("/subscriptions/#{subscription_id}/change-requests/#{request_id}/apply", {}, **)
      end

      # Discards a change request without applying it.
      def cancel_change_request(subscription_id, request_id)
        delete("/subscriptions/#{subscription_id}/change-requests/#{request_id}")
      end

      # One-step shortcut: create, add changes, preview and apply in a single call.
      def apply_subscription_changes(subscription_id, params = nil, **)
        post("/subscriptions/#{subscription_id}/change-requests/apply", params, **)
      end
    end
  end
end
