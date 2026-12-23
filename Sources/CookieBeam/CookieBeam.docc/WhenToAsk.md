# When the app must ask

How ``ConsentDecider`` decides, and what applies before a choice.

## Overview

``CookieBeamConsent/refresh()`` returns an ``EffectiveConsent`` whose ``BannerDecision/reason``
says whether to show the consent UI:

| Reason | Banner | When |
| --- | --- | --- |
| ``BannerReason/noStoredConsent`` | yes | First launch, or after ``CookieBeamConsent/reset()``. |
| ``BannerReason/revisionChanged`` | yes | The banner's `consentRevision` changed (same rule as the web consent cookie). |
| ``BannerReason/regionalRuleChanged`` | yes | The visitor now matches a different regional rule. |
| ``BannerReason/expired`` | yes | Older than `regional.consentExpiryDays`, else `consent.expiresAfterDays`. |
| ``BannerReason/newCategories`` | yes | A consent-scoped category the stored decision never covered. |
| ``BannerReason/autoGrantNotApplicable`` | yes | A stored hidden-region auto-grant, but the region now shows the banner. |
| ``BannerReason/hiddenRegion`` | no | The region hides the banner and there is no valid user choice; its auto-grant is stored, not logged. A valid user choice in such a region reports ``BannerReason/upToDate``. |
| ``BannerReason/upToDate`` | no | A valid stored decision. |

Before a decision the effective categories are the region's `defaultGrantedCategories`
(opt-in: required only; opt-out: required plus default-enabled; notice: all), as the web
runtime does. In an opt-in region the Consent Mode state before a choice is the server's
region-aware `consentMode.defaults`.

## Consent sync

Each explicit choice is stored first and then posted to the v1 consent log. Unsent records are
kept in an ordered queue of at most 20; when the queue is full the oldest is dropped so the
newest decisions are preserved. Each record carries a stable `Idempotency-Key` across retries, so
the server stores it exactly once. A failed post (network error, HTTP 429 or 5xx) stays queued
and is retried on the next ``CookieBeamConsent/refresh()``. A `409` with code
`idempotency_in_progress` is kept and retried after `Retry-After` (default 1 s, capped at
5 min). Other 4xx are dropped. A hidden-region auto-grant is never logged as a user choice.

Cross-device sync through the subject APIs needs a secure app identity exchange, which is not
designed yet; the SDK does not send a subject id.
