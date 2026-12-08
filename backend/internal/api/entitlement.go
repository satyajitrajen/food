package api

// New business requires an active entitlement. Expired and past-due outlets
// may finish orders and drawers they have already opened, but an
// administrative suspension or closure must still block those writes.

import (
	"net/http"

	"foodpos/backend/internal/auth"
	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/middleware"
	"foodpos/backend/internal/models"
)

func (s *Server) entitlementGate() func(http.Handler) http.Handler {
	return s.requireServiceEntitlement(false)
}

func (s *Server) windDownGate() func(http.Handler) http.Handler {
	return s.requireServiceEntitlement(true)
}

func (s *Server) requireServiceEntitlement(windDown bool) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			c, ok := middleware.ClaimsFrom(r.Context())
			if !ok {
				httpx.ErrorJSON(w, r, httpx.ErrUnauthorized)
				return
			}
			if c.Scope != auth.ScopeStaff {
				next.ServeHTTP(w, r)
				return
			}
			okEnt, err := s.Store.EntitlementOK(r.Context(), c.OrgID)
			if err != nil {
				httpx.ErrorJSON(w, r, httpx.NewError(500, "entitlement_check_failed", "Could not verify subscription"))
				return
			}
			if !okEnt && windDown {
				org, orgErr := s.Store.GetOrganization(r.Context(), c.OrgID)
				sub, subErr := s.Store.GetSubscription(r.Context(), c.OrgID)
				// Check both records: administrative suspension writes the
				// subscription and organization status in separate steps.
				if orgErr == nil && subErr == nil &&
					org.Status != models.OrgSuspended && org.Status != models.OrgClosed {
					switch sub.Status {
					case models.SubTrial, models.SubActive, models.SubPastDue, models.SubExpired:
						okEnt = true
					}
				}
			}
			if !okEnt {
				httpx.ErrorJSON(w, r, httpx.NewError(402, "subscription_expired",
					"Subscription does not allow this action. Contact your account owner."))
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}
