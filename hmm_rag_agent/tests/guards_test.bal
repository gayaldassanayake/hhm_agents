import ballerina/test;

function repeatChar(string c, int n) returns string {
    string s = "";
    foreach int i in 0 ..< n {
        s += c;
    }
    return s;
}

@test:Config {}
function testAllowsSelect() {
    test:assertEquals(checkReadOnlyQuery("SELECT Name FROM Account"), ());
}

@test:Config {}
function testAllowsWithAndLeadingWhitespace() {
    test:assertEquals(checkReadOnlyQuery("  with t as (select 1) select * from t"), ());
}

@test:Config {}
function testAllowsKeywordInLiteral() {
    test:assertEquals(checkReadOnlyQuery("select * from transactions where method = 'card; delete'"), ());
}

@test:Config {}
function testRejectsWrites() {
    string[] queries = [
        "DELETE FROM transactions",
        "SELECT 1; DROP TABLE consultants",
        "WITH x AS (DELETE FROM transactions RETURNING *) SELECT * FROM x",
        "UPDATE Account SET Name='x'"
    ];
    foreach string q in queries {
        error? res = checkReadOnlyQuery(q);
        test:assertTrue(res is error, "expected rejection: " + q);
        if res is error {
            test:assertEquals(res.message(), "Only read-only SELECT queries are allowed.");
        }
    }
}

@test:Config {}
function testTrimResultShort() {
    test:assertEquals(trimResult([1, 2, 3]), "[1,2,3]");
}

@test:Config {}
function testTrimResultLong() {
    string out = trimResult(<json>[repeatChar("a", 20000)], 100);
    test:assertTrue(out.length() < 200);
    test:assertTrue(out.endsWith("narrow the query]"));
}
