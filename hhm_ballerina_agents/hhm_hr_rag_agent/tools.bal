import ballerina/ai;
import ballerina/sql;
import ballerina/url;

final string:RegExp DATE_FORMAT = re `\d{4}-\d{2}-\d{2}`;

# Runs a read-only SOQL query against Salesforce and returns the rows as JSON.
# Objects: Account(Id, Name, Industry, Type, Website, NumberOfEmployees),
# Contact(Id, Name, Email, Title, AccountId),
# Opportunity(Id, Name, StageName, Amount, CloseDate, AccountId, Description).
#
# + soql - a SOQL SELECT statement, e.g. SELECT Id, Name FROM Account WHERE Industry = 'Energy'
# + return - JSON rows, or a string starting with "Error:" when the query fails
@ai:AgentTool
isolated function querySalesforce(string soql) returns string {
    error? guard = checkReadOnlyQuery(soql);
    if guard is error {
        return "Error: " + guard.message();
    }
    do {
        stream<record {}, error?> rows = check salesforceClient->query(soql);
        record {}[] result = check from record {} row in rows
            select row;
        return trimResult(stripKeys(result.toJson(), ["attributes"]));
    } on fail error e {
        return "Error: " + e.message();
    }
}

# Runs a read-only SQL query against the payments database (PostgreSQL) and returns the rows as JSON.
# Tables:
# CREATE TABLE transactions (
#   id              SERIAL PRIMARY KEY,
#   transaction_id  TEXT NOT NULL UNIQUE,
#   client_id       TEXT NOT NULL,          -- Salesforce Account Id
#   opportunity_id  TEXT,                   -- Salesforce Opportunity Id; empty for work billed outside an engagement
#   amount          NUMERIC(12,2) NOT NULL,
#   date            DATE NOT NULL,
#   method          TEXT NOT NULL,          -- 'bank transfer' or 'card'
#   updated_at      TIMESTAMPTZ(3) NOT NULL DEFAULT clock_timestamp()
# );
# CREATE TABLE consultants (
#   id              SERIAL PRIMARY KEY,
#   employee_id     TEXT NOT NULL UNIQUE,   -- SAP SuccessFactors personIdExternal
#   name            TEXT NOT NULL,
#   email           TEXT NOT NULL UNIQUE,   -- the work email, as in SAP SuccessFactors
#   practice_area   TEXT NOT NULL,
#   client_ids      TEXT[] NOT NULL,        -- Salesforce Account Ids, published as a JSON list
#   updated_at      TIMESTAMPTZ(3) NOT NULL DEFAULT clock_timestamp()
# );
#
# + sql - a single SELECT statement
# + return - JSON rows, or a string starting with "Error:" when the query is refused or fails
@ai:AgentTool
isolated function queryPayments(string sql) returns string {
    error? guard = checkReadOnlyQuery(sql);
    if guard is error {
        return "Error: " + guard.message();
    }
    do {
        sql:ParameterizedQuery q = ``;
        q.strings = [sql].cloneReadOnly();
        stream<record {}, error?> rows = postgresClient->query(q);
        record {}[] result = check from record {} row in rows
            select row;
        return trimResult(result.toJson());
    } on fail error e {
        return "Error: " + e.message();
    }
}

# Looks up employees in SAP SuccessFactors (PerPerson) and returns personIdExternal,
# personalInfoNav (firstName, lastName, startDate) and emailNav (emailAddress) as JSON.
# startDate: the date the person joined the company, as YYYY-MM-DD.
#
# + filter - optional OData $filter expression, e.g. personalInfoNav/lastName eq 'Smith'
# or personalInfoNav/startDate ge datetime'2025-01-01T00:00:00'
# + return - JSON results, or a string starting with "Error:" when the request fails
@ai:AgentTool
isolated function queryEmployees(string? filter = ()) returns string {
    string path = "/odata/v2/PerPerson?$format=json&$expand=personalInfoNav,emailNav"
        + "&$select=personIdExternal,personalInfoNav/firstName,personalInfoNav/lastName,emailNav/emailAddress,personalInfoNav/startDate";
    do {
        if filter is string && filter.trim() != "" {
            path += "&$filter=" + check url:encode(filter, "UTF-8");
        }
        json payload = check successFactorsClient->get(path);
        return trimResult(convertODataDates(stripKeys(check payload.d.results, ["__metadata"])));
    } on fail error e {
        return "Error: " + e.message();
    }
}

# Lists calendar events within a date range, across every calendar the account can see (or only `calendarId` when set).
#
# + fromDate - first day, YYYY-MM-DD (UTC)
# + toDate - last day, YYYY-MM-DD (UTC), inclusive
# + text - optional free-text search over event fields
# + return - JSON list of {calendar, summary, start, end, description, location, organizer, attendees}, or a string starting with "Error:"
@ai:AgentTool
isolated function listCalendarEvents(string fromDate, string toDate, string? text = ()) returns string {
    if !DATE_FORMAT.isFullMatch(fromDate) || !DATE_FORMAT.isFullMatch(toDate) {
        return "Error: dates must be YYYY-MM-DD";
    }
    string query = string `timeMin=${fromDate}T00:00:00Z&timeMax=${toDate}T23:59:59Z&singleEvents=true`
        + "&orderBy=startTime&maxResults=250";
    do {
        if text is string && text.trim() != "" {
            query += "&q=" + check url:encode(text, "UTF-8");
        }
        json[] items = [];
        foreach [string, string] [id, name] in check calendarsToSearch() {
            string path = string `/calendars/${check url:encode(id, "UTF-8")}/events?${query}`;
            map<json> payload = check calendarClient->get(path);
            json[] rawEvents = check (payload["items"] ?: []).ensureType();
            foreach json raw in rawEvents {
                items.push(check toEvent(raw, name));
            }
        }
        return trimResult(items);
    } on fail error e {
        return "Error: " + e.message();
    }
}

isolated function calendarsToSearch() returns [string, string][]|error {
    if calendarId != "" {
        return [[calendarId, calendarId]];
    }
    map<json> payload = check calendarClient->get("/users/me/calendarList?maxResults=250");
    json[] entries = check (payload["items"] ?: []).ensureType();
    [string, string][] calendars = [];
    foreach json entry in entries {
        map<json> c = check entry.ensureType();
        string id = check c["id"].ensureType();
        calendars.push([id, check (c["summaryOverride"] ?: c["summary"] ?: id).ensureType()]);
    }
    return calendars;
}

isolated function toEvent(json raw, string calendar) returns json|error {
    map<json> event = check raw.ensureType();
    json[] guests = check (event["attendees"] ?: []).ensureType();
    json[] attendees = [];
    foreach json guest in guests {
        map<json> g = check guest.ensureType();
        attendees.push({email: g["email"], displayName: g["displayName"]});
    }
    map<json> organizer = check (event["organizer"] ?: {}).ensureType();
    return {
        calendar,
        summary: event["summary"],
        "start": check whenOf(event["start"]),
        end: check whenOf(event["end"]),
        description: event["description"],
        location: event["location"],
        organizer: {email: organizer["email"], displayName: organizer["displayName"]},
        attendees
    };
}

isolated function whenOf(json? moment) returns json|error {
    map<json> m = check (moment ?: {}).ensureType();
    return m["dateTime"] ?: m["date"];
}
