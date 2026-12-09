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
