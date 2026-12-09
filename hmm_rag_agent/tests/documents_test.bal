import ballerina/ai;
import ballerina/test;

@test:Config {}
function folderPathJoinsNames() {
    test:assertEquals(folderPath(["Meeting Notes", "Juniper Bakery"]), "Meeting Notes/Juniper Bakery");
}

@test:Config {}
function folderPathOfRootIsEmpty() {
    test:assertEquals(folderPath([]), "");
}

@test:Config {}
function driveQueryScopesToFolder() {
    test:assertEquals(driveChildrenQuery("abc"), "'abc' in parents and trashed = false");
}

@test:Config {}
function formatMatchesNumbersBlocks() {
    ai:QueryMatch[] matches = [
        {chunk: {'type: "text-chunk", content: "one", metadata: {fileName: "A.pdf", "folder": "HR"}}, similarityScore: 0.9},
        {chunk: {'type: "text-chunk", content: "two", metadata: {fileName: "B.pdf", "folder": ""}}, similarityScore: 0.8}
    ];
    test:assertEquals(formatMatches(matches), "[1] HR/A.pdf\none\n\n[2] B.pdf\ntwo");
}

@test:Config {}
function formatMatchesHandlesNoResults() {
    test:assertEquals(formatMatches([]), "No matching documents found.");
}

@test:Config {groups: ["live-drive"]}
function drivePdfsAreIndexed() returns error? {
    int chunks = check indexDriveDocuments();
    test:assertTrue(chunks >= 13, chunks.toString());
}

@test:Config {groups: ["live-drive"], dependsOn: [drivePdfsAreIndexed]}
function searchFindsLeavePolicy() {
    test:assertTrue(searchDocuments("leave policy").includes("Leave.pdf"));
}

@test:Config {groups: ["live-drive"], dependsOn: [drivePdfsAreIndexed]}
function searchFindsMeetingNotes() {
    test:assertTrue(searchDocuments("Brightline Couriers interim findings").includes("Brightline Couriers"));
}
