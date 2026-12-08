package review_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"dodo-universe-backend/internal/review"
	"github.com/google/uuid"
)

func TestReviewsAndReportsLifecycle(t *testing.T) {
	ctx := context.Background()
	repo := review.NewMemoryRepository()
	customerID := uuid.New()
	otherUserID := uuid.New()
	vendorID := uuid.New()
	completedOrderID := uuid.New()
	pendingOrderID := uuid.New()
	adminID := uuid.New()

	repo.CompletedOrders[completedOrderID] = struct {
		CustomerID uuid.UUID
		VendorID   uuid.UUID
	}{CustomerID: customerID, VendorID: vendorID}

	svc := review.NewService(repo)

	// 1. Non-completed or unowned order must fail eligibility check
	if _, err := svc.SubmitReview(ctx, customerID, &review.CreateReviewInput{
		OrderID: pendingOrderID,
		Rating:  5,
		Comment: "Great",
	}); err == nil {
		t.Fatalf("expected error reviewing non-completed order")
	}
	if _, err := svc.SubmitReview(ctx, otherUserID, &review.CreateReviewInput{
		OrderID: completedOrderID,
		Rating:  5,
	}); err == nil {
		t.Fatalf("expected error reviewing another user's order")
	}

	// 2. Completed order succeeds and aggregates rating
	rev, err := svc.SubmitReview(ctx, customerID, &review.CreateReviewInput{
		OrderID: completedOrderID,
		Rating:  4,
		Comment: "Delivered on time",
	})
	if err != nil || rev.Status != "published" {
		t.Fatalf("expected published review, got %+v (err=%v)", rev, err)
	}

	pub, err := svc.ListPublishedReviews(ctx, &vendorID, nil)
	if err != nil || pub["total_count"] != 1 || pub["average_rating"] != 4.0 {
		t.Fatalf("unexpected published summary: %+v (err=%v)", pub, err)
	}

	// 3. Admin hides review -> excluded from published
	if _, err := svc.ModerateReview(ctx, rev.ID, "hidden"); err != nil {
		t.Fatalf("moderate review failed: %v", err)
	}
	pubAfter, _ := svc.ListPublishedReviews(ctx, &vendorID, nil)
	if pubAfter["total_count"] != 0 {
		t.Fatalf("expected hidden review excluded from published, got %+v", pubAfter)
	}

	// 4. Customer submits report and Admin resolves it
	rep, err := svc.SubmitReport(ctx, customerID, &review.CreateReportInput{
		OrderID:     &completedOrderID,
		Subject:     "Damaged packaging",
		Description: "Two bags torn on arrival",
	})
	if err != nil || rep.Status != "open" {
		t.Fatalf("expected open report, got %+v (err=%v)", rep, err)
	}
	resolved, err := svc.UpdateReport(ctx, rep.ID, adminID, &review.UpdateReportInput{
		Status:          "resolved",
		ResolutionNotes: "Partial credit issued",
	})
	if err != nil || resolved.Status != "resolved" {
		t.Fatalf("expected resolved report, got %+v (err=%v)", resolved, err)
	}

	// 5. Real CSV export contains actual records
	h := review.NewHandler(svc)
	req := httptest.NewRequest(http.MethodGet, "/api/v1/admin/reviews/export", nil)
	rec := httptest.NewRecorder()
	h.HandleAdminExportCSV(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "Damaged packaging") {
		t.Fatalf("expected CSV with real report data, got %d: %s", rec.Code, rec.Body.String())
	}
}
