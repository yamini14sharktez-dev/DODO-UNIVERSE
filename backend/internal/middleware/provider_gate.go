package middleware

import (
	"net/http"

	"dodo-universe-backend/internal/database"
	"dodo-universe-backend/pkg/response"
	"github.com/google/uuid"
)

// RequireGlobalVendorApproved enforces that the authenticated user has an approved Global Vendor Registration.
// Access to Main Services, service applications, and category suggestions is strictly rejected (HTTP 403)
// if global vendor registration is not approved.
func RequireGlobalVendorApproved(store database.Store) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			claims, ok := GetClaims(r)
			if !ok {
				response.Unauthorized(w, "Authentication required")
				return
			}
			userID, err := uuid.Parse(claims.UserID)
			if err != nil {
				response.Unauthorized(w, "Invalid user identifier")
				return
			}

			reg, err := store.Vendor().GetGlobalVendorRegistration(r.Context(), userID)
			if err != nil || reg == nil || reg.Status != "approved" {
				currStatus := "not_registered"
				rejectionReason := ""
				reviewNotes := ""
				if reg != nil {
					currStatus = reg.Status
					rejectionReason = reg.RejectionReason
					reviewNotes = reg.ReviewNotes
				}
				response.Error(w, http.StatusForbidden, "GLOBAL_VENDOR_NOT_APPROVED", "You must obtain Admin approval for your Global Vendor Registration before accessing Main Services.", map[string]interface{}{
					"current_status":   currStatus,
					"rejection_reason": rejectionReason,
					"review_notes":     reviewNotes,
				})
				return
			}

			next.ServeHTTP(w, r)
		})
	}
}
