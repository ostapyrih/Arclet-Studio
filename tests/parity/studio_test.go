// Run inside a disposable checkout of server/internal/clouddata.
// Use Network's own isolated PostgreSQL test helper and real HTTP handler.
package clouddata

import (
	"context"
	"database/sql"
	"encoding/json"
	"net/http/httptest"
	"os"
	"strconv"
	"strings"
	"testing"
)

func TestStudioParity(t *testing.T) {
	db := disposable(t)
	_, err := db.Exec(`ALTER SCHEMA arclet_cloud_data RENAME TO arclet_game_cloud;
 ALTER TABLE arclet_game_cloud.cd_collections ADD COLUMN shared boolean DEFAULT false, ADD COLUMN access_rules jsonb;
 ALTER TABLE arclet_game_cloud.cd_objects DROP CONSTRAINT cd_objects_pkey,
 ALTER COLUMN owner_id DROP NOT NULL, ADD UNIQUE NULLS NOT DISTINCT (environment,game,name,kind,owner_id,key)`)
	must(t, err)
	var fixture struct {
		Collections map[string]struct {
			Scope string
			Rules json.RawMessage
		}
		Cases [][]any
	}
	raw, err := os.ReadFile("cases.json")
	must(t, err)
	must(t, json.Unmarshal(raw, &fixture))
	for name, c := range fixture.Collections {
		_, err = db.Exec(`INSERT INTO arclet_game_cloud.cd_collections(environment,game,name,kind,schema_version,owner_limit,byte_limit,item_limit,shared,access_rules)
 VALUES('development','garden',$1,'database',1,256,67108864,1024,$2,$3)`, name, c.Scope == "shared", string(c.Rules))
		must(t, err)
	}
	actor := scope()
	api, err := NewGameDatabaseAPI(db, func(_ context.Context, _ *sql.Tx, token string) (Launch, error) {
		a := actor
		a.AccountID, _ = strconv.ParseInt(token, 10, 64)
		return Launch{Scope: a, Channel: "developer"}, nil
	})
	must(t, err)
	for i, c := range fixture.Cases {
		method := c[1].(string)
		r := httptest.NewRequest(method, "/api/v1/cloud-data/database/"+c[2].(string)+"/item", strings.NewReader(c[5].(string)))
		r.Header.Set("Authorization", "Bearer "+strconv.Itoa(int(c[0].(float64))))
		if method != "GET" {
			r.Header.Set("Arclet-Schema", strconv.Itoa(int(c[3].(float64))))
			r.Header.Set("Arclet-Revision", strconv.Itoa(int(c[4].(float64))))
			r.Header.Set("Content-Type", "application/json")
		}
		w := httptest.NewRecorder()
		api.ServeHTTP(w, r)
		if want := int(c[6].(float64)); w.Code != want {
			t.Fatalf("case %d: got %d want %d", i, w.Code, want)
		}
	}
	t.Log("verified", len(fixture.Cases), "Studio cases")
}
