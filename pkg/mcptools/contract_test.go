package mcptools

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"reflect"
	"testing"

	"github.com/mark3labs/mcp-go/mcp"
	mcputils "sonatypeiq-mcp/pkg/helpers"
	"sonatypeiq-mcp/pkg/mcpconfig"
)

func setContractTestConfig(endpoint string) {
	mcputils.SetConfig(&mcputils.Config{
		Upstream: mcpconfig.UpstreamConfig{Endpoint: endpoint},
		Auth: mcpconfig.AuthConfig{
			Backend: mcpconfig.BackendAuthConfig{
				Static: mcpconfig.StaticAuthConfig{
					BearerToken: "Basic dGVzdDpzZWNyZXQ=",
				},
			},
		},
	})
}

func TestGetApplicationsHTTPContract(t *testing.T) {
	var gotMethod string
	var gotPath string
	var gotPublicIDs []string
	var gotIncludeCategories string
	var gotAuthorization string

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotMethod = r.Method
		gotPath = r.URL.Path
		gotPublicIDs = r.URL.Query()["publicId"]
		gotIncludeCategories = r.URL.Query().Get("includeCategories")
		gotAuthorization = r.Header.Get("Authorization")
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"applications":[]}`))
	}))
	defer ts.Close()
	setContractTestConfig(ts.URL)

	req := mcp.CallToolRequest{Params: mcp.CallToolParams{
		Name: "GetApplications",
		Arguments: map[string]interface{}{
			"publicId":          []interface{}{"app1", "app2"},
			"includeCategories": true,
		},
	}}
	result, err := GetApplicationsHandler(context.Background(), req)
	if err != nil {
		t.Fatalf("GetApplicationsHandler returned error: %v", err)
	}
	if result == nil || result.IsError {
		t.Fatalf("GetApplicationsHandler returned an error result: %#v", result)
	}

	if gotMethod != http.MethodGet {
		t.Errorf("method: got %q, want GET", gotMethod)
	}
	if gotPath != "/api/v2/applications" {
		t.Errorf("path: got %q, want /api/v2/applications", gotPath)
	}
	if !reflect.DeepEqual(gotPublicIDs, []string{"app1", "app2"}) {
		t.Errorf("publicId query: got %#v, want repeated publicId values", gotPublicIDs)
	}
	if gotIncludeCategories != "true" {
		t.Errorf("includeCategories: got %q, want true", gotIncludeCategories)
	}
	if gotAuthorization != "Basic dGVzdDpzZWNyZXQ=" {
		t.Errorf("Authorization: got %q", gotAuthorization)
	}
}

func TestAddApplicationHTTPContract(t *testing.T) {
	var gotMethod string
	var gotPath string
	var gotContentType string
	var gotBody map[string]interface{}

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotMethod = r.Method
		gotPath = r.URL.Path
		gotContentType = r.Header.Get("Content-Type")
		if err := json.NewDecoder(r.Body).Decode(&gotBody); err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"id":"new-app-id"}`))
	}))
	defer ts.Close()
	setContractTestConfig(ts.URL)

	body := map[string]interface{}{
		"publicId":       "acceptance-app",
		"name":           "Acceptance App",
		"organizationId": "org-id",
	}
	req := mcp.CallToolRequest{Params: mcp.CallToolParams{
		Name:      "AddApplication",
		Arguments: map[string]interface{}{"body": body},
	}}
	result, err := AddApplicationHandler(context.Background(), req)
	if err != nil {
		t.Fatalf("AddApplicationHandler returned error: %v", err)
	}
	if result == nil || result.IsError {
		t.Fatalf("AddApplicationHandler returned an error result: %#v", result)
	}

	if gotMethod != http.MethodPost {
		t.Errorf("method: got %q, want POST", gotMethod)
	}
	if gotPath != "/api/v2/applications" {
		t.Errorf("path: got %q, want /api/v2/applications", gotPath)
	}
	if gotContentType != "application/json" {
		t.Errorf("Content-Type: got %q, want application/json", gotContentType)
	}
	if !reflect.DeepEqual(gotBody, body) {
		t.Errorf("body: got %#v, want %#v", gotBody, body)
	}
}

func TestGetApplicationPathContract(t *testing.T) {
	var gotMethod string
	var gotPath string

	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotMethod = r.Method
		gotPath = r.URL.Path
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"id":"app-id"}`))
	}))
	defer ts.Close()
	setContractTestConfig(ts.URL)

	req := mcp.CallToolRequest{Params: mcp.CallToolParams{
		Name:      "GetApplication",
		Arguments: map[string]interface{}{"applicationId": "app-id"},
	}}
	result, err := GetApplicationHandler(context.Background(), req)
	if err != nil {
		t.Fatalf("GetApplicationHandler returned error: %v", err)
	}
	if result == nil || result.IsError {
		t.Fatalf("GetApplicationHandler returned an error result: %#v", result)
	}

	if gotMethod != http.MethodGet {
		t.Errorf("method: got %q, want GET", gotMethod)
	}
	if gotPath != "/api/v2/applications/app-id" {
		t.Errorf("path: got %q, want /api/v2/applications/app-id", gotPath)
	}
}
