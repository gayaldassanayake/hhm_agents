import ballerina/lang.regexp;
import ballerina/test;

@test:Config {groups: ["live"]}
function paymentsCountWorks() {
    string r = queryPayments("SELECT count(*) AS n FROM transactions");
    test:assertTrue(r.includes("\"n\""), r);
    test:assertFalse(r.startsWith("Error"), r);
}

@test:Config {groups: ["live"]}
function paymentsRefusesWrites() {
    test:assertTrue(queryPayments("DELETE FROM transactions").startsWith("Error: Only read-only"));
}

@test:Config {groups: ["live"]}
function salesforceReturnsAccounts() {
    string r = querySalesforce("SELECT Id, Name FROM Account LIMIT 2");
    test:assertTrue(r.includes("\"Name\""), r);
}

@test:Config {groups: ["live"]}
function salesforceSurfacesBackendError() {
    test:assertTrue(querySalesforce("SELECT Nope FROM Account").startsWith("Error:"));
}

@test:Config {groups: ["live"]}
function employeesReturnsIds() {
    string r = queryEmployees();
    test:assertTrue(r.includes("personIdExternal"), r);
}

@test:Config {groups: ["live-calendar"]}
function calendarEventsDoNotError() {
    test:assertFalse(listCalendarEvents("2026-12-01", "2026-12-01").startsWith("Error"));
}

@test:Config {groups: ["live"]}
function employeesFilterReturnsExactPerson() returns error? {
    string all = queryEmployees();
    regexp:Groups? found = (re `"personIdExternal":"([^"]+)"`).findGroups(all);
    test:assertTrue(found is regexp:Groups, all);
    string id = (<regexp:Span>(<regexp:Groups>found)[1]).substring();
    string r = queryEmployees(string `personIdExternal eq '${id}'`);
    json[] rows = check (check r.fromJsonString()).ensureType();
    test:assertEquals(rows.length(), 1, r);
    test:assertEquals(check rows[0].personIdExternal, id);
}

@test:Config {}
function calendarRejectsBadDates() {
    string r = listCalendarEvents("2026-12-01&x=1", "2026-12-01");
    test:assertEquals(r, "Error: dates must be YYYY-MM-DD");
}

@test:Config {groups: ["live"]}
function employeesStartDateIsReadable() returns error? {
    string r = queryEmployees("personalInfoNav/startDate ge datetime'2025-01-01T00:00:00'"
        + " and personalInfoNav/startDate lt datetime'2025-04-01T00:00:00'");
    json[] rows = check (check r.fromJsonString()).ensureType();
    test:assertTrue(rows.length() > 0, r);
    foreach json row in rows {
        json[] info = check (check row.personalInfoNav.results).ensureType();
        string d = check (check info[0].startDate).ensureType();
        test:assertTrue(DATE_FORMAT.isFullMatch(d), d);
        test:assertTrue(d >= "2025-01-01" && d < "2025-04-01", d);
    }
}

@test:Config {}
function stripKeysRemovesNestedKeys() {
    json r = stripKeys({a: 1, "__metadata": {x: 1}, n: {results: [{"__metadata": 1, b: 2}]}}, ["__metadata"]);
    test:assertEquals(r, {a: 1, n: {results: [{b: 2}]}});
}

@test:Config {}
function convertsODataDates() {
    json r = convertODataDates({d: "/Date(1736121600000)/", n: [{d: "/Date(-86400000)/"}], s: "x"});
    test:assertEquals(r, {d: "2025-01-06", n: [{d: "1969-12-31"}], s: "x"});
}
