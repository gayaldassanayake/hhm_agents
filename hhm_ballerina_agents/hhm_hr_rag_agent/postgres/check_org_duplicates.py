"""Read-only: report Accounts and Opportunities in the Salesforce org that share a name with the full-scale dataset's records.

    SALESFORCE_BASE_URL=... SALESFORCE_CLIENT_ID=... SALESFORCE_CLIENT_SECRET=... \
        python3 -I check_org_duplicates.py <full-scale/salesforce dir>

Exit code 0 when no duplicates, 3 when duplicates exist, 1 on errors.
"""

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request


def env(name):
    value = os.environ.get(name)
    if not value:
        sys.exit(f"Set {name}.")
    return value


def call(request):
    try:
        with urllib.request.urlopen(request) as response:
            return json.loads(response.read())
    except urllib.error.HTTPError as e:
        sys.exit(f"{request.get_method()} {request.full_url.split('?')[0]} failed ({e.code})")


def soql_list(values):
    return ", ".join("'" + v.replace("\\", "\\\\").replace("'", "\\'") + "'" for v in values)


def main():
    folder = sys.argv[1]
    base = env("SALESFORCE_BASE_URL").rstrip("/")
    form = urllib.parse.urlencode({"grant_type": "client_credentials", "client_id": env("SALESFORCE_CLIENT_ID"),
                                   "client_secret": env("SALESFORCE_CLIENT_SECRET")}).encode()
    token = call(urllib.request.Request(base + "/services/oauth2/token", data=form, method="POST"))
    headers = {"Authorization": "Bearer " + token["access_token"]}
    instance = token["instance_url"]
    versions = [v["url"] for v in call(urllib.request.Request(instance + "/services/data/", headers=headers))
                if v["url"].rsplit("/", 1)[-1].startswith("v")]

    def query(soql):
        url = instance + versions[-1] + "/query?q=" + urllib.parse.quote(soql)
        out = []
        while url:
            page = call(urllib.request.Request(url, headers=headers))
            out += page["records"]
            url = instance + page["nextRecordsUrl"] if page.get("nextRecordsUrl") else None
        return out

    with open(os.path.join(folder, "Account.json")) as fh:
        names = [a["Name"] for a in json.load(fh)["records"]]
    dup_accounts = query(f"SELECT Name, COUNT(Id) c FROM Account WHERE Name IN ({soql_list(names)}) "
                         "GROUP BY Name HAVING COUNT(Id) > 1")
    ids = [r["Id"] for r in query(f"SELECT Id FROM Account WHERE Name IN ({soql_list(names)})")]
    dup_opps = []
    for start in range(0, len(ids), 50):
        dup_opps += query(f"SELECT AccountId, Name, COUNT(Id) c FROM Opportunity "
                          f"WHERE AccountId IN ({soql_list(ids[start:start + 50])}) GROUP BY AccountId, Name HAVING COUNT(Id) > 1")

    print(f"org Accounts matching the dataset's {len(names)} names: {len(ids)}")
    print(f"duplicate Account names: {len(dup_accounts)}")
    print(f"duplicate Opportunity names within one Account: {len(dup_opps)}")
    all_opp = []
    for start in range(0, len(ids), 50):
        all_opp += [r["Name"] for r in query(
            f"SELECT Name FROM Opportunity WHERE AccountId IN ({soql_list(ids[start:start + 50])})")]
    cross = len(all_opp) - len(set(all_opp))
    print(f"Opportunities on those Accounts: {len(all_opp)}, distinct names: {len(set(all_opp))}, "
          f"name collisions across Accounts: {cross}")
    for r in dup_accounts[:10]:
        print("  duplicate Account:", r["Name"], r["c"])
    return 3 if dup_accounts or dup_opps or cross else 0


if __name__ == "__main__":
    sys.exit(main())
