package auth_system

import (
	"net/http"

	"moxton-ranch/backend/internal/apierror"
)

type Role string

const (
	RoleOwner    Role = "owner"
	RoleAdmin    Role = "admin"
	RoleOperator Role = "operator"
	RoleViewer   Role = "viewer"
)

type Principal struct {
	UserID     string
	RanchRoles map[string]Role
}

type APIError = apierror.Error

func GuardRanchAccess(principal *Principal, requestedRanchID, resourceRanchID string, allowed ...Role) *APIError {
	if principal == nil {
		return apierror.New(http.StatusUnauthorized, "UNAUTHORIZED", "Authentication is required.")
	}
	if requestedRanchID == "" || requestedRanchID != resourceRanchID {
		return apierror.New(http.StatusNotFound, "NOT_FOUND", "The requested resource was not found.")
	}
	role, member := principal.RanchRoles[requestedRanchID]
	if !member {
		return apierror.New(http.StatusNotFound, "NOT_FOUND", "The requested resource was not found.")
	}
	for _, permitted := range allowed {
		if role == permitted && validRole(permitted) {
			return nil
		}
	}
	return apierror.New(http.StatusForbidden, "FORBIDDEN", "You do not have permission to perform this action.")
}

func RequireRead(principal *Principal, ranchID, resourceRanchID string) *APIError {
	return GuardRanchAccess(principal, ranchID, resourceRanchID, RoleOwner, RoleAdmin, RoleOperator, RoleViewer)
}

func RequireImportAndUpload(principal *Principal, ranchID, resourceRanchID string) *APIError {
	return GuardRanchAccess(principal, ranchID, resourceRanchID, RoleOwner, RoleAdmin, RoleOperator)
}

func RequireMaintainZoneFlockDevice(principal *Principal, ranchID, resourceRanchID string) *APIError {
	return GuardRanchAccess(principal, ranchID, resourceRanchID, RoleOwner, RoleAdmin)
}

func RequireEditRanchAndAdminRoles(principal *Principal, ranchID, resourceRanchID string) *APIError {
	return GuardRanchAccess(principal, ranchID, resourceRanchID, RoleOwner)
}

func RequireInviteMember(principal *Principal, ranchID, resourceRanchID string, invitedRole Role) *APIError {
	if failure := GuardRanchAccess(principal, ranchID, resourceRanchID, RoleOwner, RoleAdmin); failure != nil {
		return failure
	}
	switch invitedRole {
	case RoleAdmin:
		if principal.RanchRoles[ranchID] != RoleOwner {
			return apierror.New(http.StatusForbidden, "FORBIDDEN", "Only an owner can invite an administrator.")
		}
	case RoleOperator, RoleViewer:
	default:
		return apierror.New(http.StatusForbidden, "FORBIDDEN", "This member role cannot be invited.")
	}
	return nil
}

func validRole(role Role) bool {
	switch role {
	case RoleOwner, RoleAdmin, RoleOperator, RoleViewer:
		return true
	default:
		return false
	}
}
