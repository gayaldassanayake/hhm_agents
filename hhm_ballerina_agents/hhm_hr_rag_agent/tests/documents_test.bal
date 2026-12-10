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

function driveFile(string id, string modifiedTime = "t1", string name = "A.pdf", string folder = "HR") returns DriveFile =>
    {id, name, folder, modifiedTime};

function indexedFile(string id, string modifiedTime = "t1", string name = "A.pdf", string folder = "HR") returns IndexedFile =>
    {fileId: id, fileName: name, folder, modifiedTime, chunkCount: 3};

@test:Config {}
function syncPlanAddsEverythingToAnEmptyStore() {
    SyncPlan plan = planSync([driveFile("a"), driveFile("b")], []);
    test:assertEquals(plan.toAdd.map(f => f.id), ["a", "b"]);
    test:assertEquals(plan.toUpdate.length(), 0);
    test:assertEquals(plan.toRemove.length(), 0);
    test:assertEquals(plan.unchanged, 0);
}

@test:Config {}
function syncPlanSkipsUnchangedFiles() {
    SyncPlan plan = planSync([driveFile("a")], [indexedFile("a")]);
    test:assertEquals(plan.unchanged, 1);
    test:assertEquals(plan.toAdd.length() + plan.toUpdate.length() + plan.toRemove.length(), 0);
}

@test:Config {}
function syncPlanUpdatesFilesWithNewModifiedTime() {
    SyncPlan plan = planSync([driveFile("a", modifiedTime = "t2")], [indexedFile("a")]);
    test:assertEquals(plan.toUpdate.map(f => f.id), ["a"]);
    test:assertEquals(plan.unchanged, 0);
}

@test:Config {}
function syncPlanUpdatesRenamedOrMovedFiles() {
    SyncPlan plan = planSync([driveFile("a", name = "B.pdf"), driveFile("b", folder = "Legal")],
            [indexedFile("a"), indexedFile("b")]);
    test:assertEquals(plan.toUpdate.map(f => f.id), ["a", "b"]);
}

@test:Config {}
function syncPlanRemovesFilesGoneFromDrive() {
    SyncPlan plan = planSync([driveFile("a")], [indexedFile("a"), indexedFile("gone")]);
    test:assertEquals(plan.toRemove.map(f => f.fileId), ["gone"]);
    test:assertEquals(plan.unchanged, 1);
}

@test:Config {}
function syncPlanMixesAllOutcomes() {
    SyncPlan plan = planSync(
            [driveFile("new"), driveFile("same"), driveFile("edited", modifiedTime = "t2")],
            [indexedFile("same"), indexedFile("edited"), indexedFile("gone")]);
    test:assertEquals(plan.toAdd.map(f => f.id), ["new"]);
    test:assertEquals(plan.toUpdate.map(f => f.id), ["edited"]);
    test:assertEquals(plan.toRemove.map(f => f.fileId), ["gone"]);
    test:assertEquals(plan.unchanged, 1);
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
