"""A fake GitHub behind the `gh` stub (tests/stubs/gh), for the roadmap module's tests. Python 3.8, standard library.

The whole fake GitHub is one JSON file, $STUB_GH_STATE: owners, repos, labels, milestones, issues, projects
(with their fields, options, workflows and linked repos) and per-operation call counters. Every call is
read from it and written back to it, so a second run of the module sees what the first one left.

Dispatch is on the GraphQL operationName (RepoInfo, OwnerInfo, FindProjects, ProjectByNumber, BoardDetails,
CreateProject, LinkProject, CreateField, IssueNode, AddItem, SetField, AddSubIssue, PrChecks, MergePr) and on these REST routes: GET/POST repos/<o>/<r>/labels (listLabels,
createLabel), GET/POST .../milestones (listMilestones, createMilestone), GET/POST .../issues (listIssues,
createIssue). Anything else exits 1 and is logged, so a test sees the module reaching for a call it should
not make. Inputs are validated the way the real schema does: a field option needs a name, a color from the
enum and a description; a duplicate field, label or milestone name is refused.

Every call appends one JSON line to $STUB_LOG/gh.jsonl: t (epoch seconds), op, kind (graphql|rest), method,
path, mutating, root (the GraphQL mutation field), name (the label, milestone, project or field named),
fail (the injected failure, if any) and applied.

Failure injection: $STUB_GH_FAIL="<op>:<nth>:<mode>[:applied]", several separated by commas. <nth> is the
call count of that op over the life of the state file, 1-based: N, N-M (a range) or N+ (that call and every
later one). <mode> is 502, 504, ratelimit, secondary, timeout (the call hangs for $STUB_GH_HANG seconds,
default 30, after writing its pid to $STUB_LOG/gh-timeout.pid, as a gh that never answers) or scopes.
":applied" performs the write and then fails, as a response lost after GitHub did the work.

$STUB_GH_PAGE caps the page size of GraphQL connections (default 100), so a test can force pagination.

Pull requests (PrChecks, MergePr) live in s["pulls"]["<owner>/<repo>"], a list of {number, id, state (OPEN, CLOSED
or MERGED), headRefOid, contexts (CheckRun and StatusContext nodes as GitHub returns them), before_polls,
after_polls}. before_polls[n] is merged into the pull request just before the answer to the n+1st poll (the first
page of PrChecks), after_polls[n] just after it: a test scripts a check turning green, or the head moving between
the poll and the merge. A pull request with no contexts has statusCheckRollup null, as on GitHub; otherwise its rollup state is worked out from
the checks, unless the pull request holds rollup_state. MergePr refuses
a closed pull request and an expectedHeadOid that is not the head, as GitHub does; on success it sets state
MERGED and records merged_with (the merge method) and merged_head.

Release and session tests also use these: REST GET repos/<o>/<r>/commits/<sha>/pulls (op commitPulls) answers
s["commit_pulls"][<sha>], a list of {number, merged_at, base: {ref}}; `gh repo view --json nameWithOwner -q ...`
(op repoView) answers s["current_repo"], else the first repo; `gh pr view <n> --json title,body` (op prView) reads
s["pulls"][<repo>] rows with title and body; `gh issue view <n> --json state -q .state` (op issueView) reads
s["issues"][<repo>] rows and prints OPEN or CLOSED. -q takes only `.field`. Failure injection works on these ops.
"""
import json
import os
import re
import sys
import time

DEFAULT_STATE = {
    "owners": {}, "repos": {}, "labels": {}, "milestones": {}, "issues": {}, "projects": [],
    "calls": {}, "seq": {}, "subissues": [], "pulls": {},
}
COLORS = ("GRAY", "BLUE", "GREEN", "YELLOW", "ORANGE", "RED", "PINK", "PURPLE")
FIELD_TYPES = ("TEXT", "SINGLE_SELECT", "MULTI_SELECT", "NUMBER", "DATE", "ITERATION")
DEFAULT_WORKFLOWS = (
    ("Auto-add sub-issues to project", False), ("Auto-add to project", False), ("Auto-close issue", False),
    ("Item added to project", True), ("Item closed", True), ("Pull request linked to issue", True),
    ("Pull request merged", True),
)


class Fail(Exception):
    """An error answer: what gh prints on stdout and stderr, and its exit code (always 1)."""

    def __init__(self, out, err):
        Exception.__init__(self, err)
        self.out = out
        self.err = err


def path_of_state():
    p = os.environ.get("STUB_GH_STATE", "")
    if not p:
        sys.stderr.write("fake gh: STUB_GH_STATE is not set\n")
        sys.exit(1)
    return p


def load():
    p = path_of_state()
    try:
        with open(p, encoding="utf-8") as f:
            s = json.load(f)
    except FileNotFoundError:
        s = {}
    for k, v in DEFAULT_STATE.items():
        s.setdefault(k, json.loads(json.dumps(v)))
    return s


def save(s):
    p = path_of_state()
    tmp = p + ".tmp.%d" % os.getpid()
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(s, f, indent=1, sort_keys=True)
    os.replace(tmp, p)


def next_id(s, kind):
    s["seq"][kind] = s["seq"].get(kind, 0) + 1
    return s["seq"][kind]


def log(rec):
    d = os.environ.get("STUB_LOG", "")
    if not d:
        return
    rec["t"] = time.time()
    with open(os.path.join(d, "gh.jsonl"), "a", encoding="utf-8") as f:
        f.write(json.dumps(rec, sort_keys=True, separators=(",", ":")) + "\n")


def in_range(spec, n):
    if spec.endswith("+"):
        return n >= int(spec[:-1])
    if "-" in spec:
        lo, hi = spec.split("-", 1)
        return int(lo) <= n <= int(hi)
    return n == int(spec)


def injected(s, op):
    """(mode, applied) when STUB_GH_FAIL names this call, else (None, False); counts the call either way."""
    s["calls"][op] = n = s["calls"].get(op, 0) + 1
    for spec in os.environ.get("STUB_GH_FAIL", "").split(","):
        parts = spec.split(":")
        if len(parts) >= 3 and parts[0] == op and in_range(parts[1], n):
            return parts[2], len(parts) > 3 and parts[3] == "applied"
    return None, False


def hang(mode):
    """A gh that never answers: write the pid for the test to check it was killed, then sleep."""
    if mode == "timeout":
        with open(os.path.join(os.environ.get("STUB_LOG", "."), "gh-timeout.pid"), "w") as f:
            f.write("%d\n" % os.getpid())
        time.sleep(float(os.environ.get("STUB_GH_HANG", "30")))


def failure(mode):
    """The Fail for an injected mode."""
    if mode == "502":
        return Fail('{"message":"Bad Gateway"}', "gh: Bad Gateway (HTTP 502)")
    if mode in ("504", "timeout"):
        return Fail('{"message":"Gateway Timeout"}', "gh: Gateway Timeout (HTTP 504)")
    if mode == "ratelimit":
        return Fail('{"message":"API rate limit exceeded for user ID 1."}', "gh: API rate limit exceeded for user ID 1. (HTTP 403)")
    if mode == "secondary":
        msg = "You have exceeded a secondary rate limit. Please wait a few minutes before you try again."
        return Fail(json.dumps({"message": msg}), "gh: %s (HTTP 403)" % msg)
    if mode == "scopes":
        msg = "Your token has not been granted the required scopes to execute this query."
        return Fail(json.dumps({"data": None, "errors": [{"type": "INSUFFICIENT_SCOPES", "message": msg}]}), "gh: " + msg)
    raise SystemExit("fake gh: unknown failure mode %r" % mode)


def gql_error(message, etype="UNPROCESSABLE"):
    body = json.dumps({"data": None, "errors": [{"type": etype, "message": message}]})
    return Fail(body, "gh: " + message)


def rest_error(status, message, errors=None):
    body = {"message": message, "status": str(status)}
    if errors:
        body["errors"] = errors
    return Fail(json.dumps(body), "gh: %s (HTTP %d)" % (message, status))


# ---------------------------------------------------------------------------------------------
# GraphQL
# ---------------------------------------------------------------------------------------------


def page_of(items, after):
    size = int(os.environ.get("STUB_GH_PAGE", "100"))
    start = int(after) if after else 0
    chunk = items[start:start + size]
    more = start + size < len(items)
    return chunk, {"hasNextPage": more, "endCursor": str(start + size) if more else None}


def project_view(p):
    return {"id": p["id"], "number": p["number"], "title": p["title"], "closed": p.get("closed", False), "url": p["url"]}


def find_project(s, key, value):
    for p in s["projects"]:
        if p[key] == value:
            return p
    return None


def field_node(f):
    node = {"__typename": "ProjectV2SingleSelectField" if f["dataType"] == "SINGLE_SELECT" else "ProjectV2Field",
            "id": f["id"], "name": f["name"], "dataType": f["dataType"]}
    if f["dataType"] == "SINGLE_SELECT":
        node["options"] = f["options"]
    return node


def new_project(s, owner, title):
    n = max([p["number"] for p in s["projects"]] + [0]) + 1
    kind = "orgs" if s["owners"][owner]["type"] == "Organization" else "users"
    p = {"id": "PVT_%d" % next_id(s, "project"), "number": n, "title": title, "closed": False, "owner": owner,
         "url": "https://github.com/%s/%s/projects/%d" % (kind, owner, n), "repos": [], "fields": [], "workflows": []}
    for name, dtype in (("Title", "TITLE"), ("Assignees", "ASSIGNEES")):
        p["fields"].append({"id": "PVTF_%d" % next_id(s, "field"), "name": name, "dataType": dtype})
    status = {"id": "PVTSSF_%d" % next_id(s, "field"), "name": "Status", "dataType": "SINGLE_SELECT", "options": []}
    for name, color in (("Todo", "GREEN"), ("In Progress", "YELLOW"), ("Done", "PURPLE")):
        status["options"].append({"id": "opt%d" % next_id(s, "option"), "name": name, "color": color, "description": ""})
    p["fields"].append(status)
    p["status_at_creation"] = json.loads(json.dumps(status))
    for name, enabled in DEFAULT_WORKFLOWS:
        p["workflows"].append({"id": "PVTW_%d" % next_id(s, "workflow"), "number": next_id(s, "wfnum"), "name": name, "enabled": enabled})
    s["projects"].append(p)
    return p


def op_repo_info(s, v):
    r = s["repos"].get("%s/%s" % (v["owner"], v["name"]))
    return {"repository": {"id": r["id"], "nameWithOwner": "%s/%s" % (v["owner"], v["name"])} if r else None}


def op_owner_info(s, v):
    o = s["owners"].get(v["login"])
    return {"repositoryOwner": {"__typename": o["type"], "id": o["id"], "login": v["login"]} if o else None}


def op_find_projects(s, v):
    mine = [project_view(p) for p in s["projects"] if p["owner"] == v["login"]]
    nodes, info = page_of(mine, v.get("after"))
    return {"repositoryOwner": {"projectsV2": {"nodes": nodes, "pageInfo": info}}}


def op_project_by_number(s, v):
    p = find_project(s, "number", v["number"])
    if p is not None and p["owner"] != v["login"]:
        p = None
    return {"repositoryOwner": {"projectV2": project_view(p) if p else None}}


def op_board_details(s, v):
    p = find_project(s, "id", v["id"])
    if p is None:
        return {"node": None}
    repos = [{"id": r, "nameWithOwner": next((k for k, x in s["repos"].items() if x["id"] == r), r)} for r in p["repos"]]
    node = project_view(p)
    node["repositories"] = {"nodes": repos, "pageInfo": {"hasNextPage": False}}
    node["fields"] = {"nodes": [field_node(f) for f in p["fields"]], "pageInfo": {"hasNextPage": False}}
    node["workflows"] = {"nodes": p["workflows"], "pageInfo": {"hasNextPage": False}}
    return {"node": node}


def op_create_project(s, v):
    i = v["input"]
    owner = next((k for k, o in s["owners"].items() if o["id"] == i.get("ownerId")), None)
    if owner is None:
        raise gql_error("Could not resolve to an Organization or User with the id %r." % i.get("ownerId"), "NOT_FOUND")
    if not str(i.get("title", "")).strip():
        raise gql_error("Title can't be blank")
    p = new_project(s, owner, i["title"])
    return {"createProjectV2": {"projectV2": project_view(p)}}


def op_link_project(s, v):
    i = v["input"]
    p = find_project(s, "id", i.get("projectId"))
    repo = next((r for r in s["repos"].values() if r["id"] == i.get("repositoryId")), None)
    if p is None or repo is None:
        raise gql_error("Could not resolve the project or repository id.", "NOT_FOUND")
    if repo["id"] not in p["repos"]:
        p["repos"].append(repo["id"])
    return {"linkProjectV2ToRepository": {"repository": {"id": repo["id"]}}}


def op_create_field(s, v):
    i = v["input"]
    allowed = {"clientMutationId", "projectId", "dataType", "name", "singleSelectOptions"}
    extra = sorted(set(i) - allowed)
    if extra:
        raise gql_error("InputObject 'CreateProjectV2FieldInput' doesn't accept argument '%s'" % extra[0], "argumentNotAccepted")
    p = find_project(s, "id", i.get("projectId"))
    if p is None:
        raise gql_error("Could not resolve to a node with the global id of %r." % i.get("projectId"), "NOT_FOUND")
    if i.get("dataType") not in FIELD_TYPES:
        raise gql_error("Variable $input got invalid value for dataType: %r" % i.get("dataType"), "variableMismatch")
    if not str(i.get("name", "")).strip():
        raise gql_error("Name can't be blank")
    if any(f["name"].lower() == i["name"].lower() for f in p["fields"]):
        raise gql_error("Name has already been taken")
    options = []
    for o in i.get("singleSelectOptions") or []:
        if sorted(o) != ["color", "description", "name"] or o["color"] not in COLORS or not isinstance(o["description"], str) or not o["name"]:
            raise gql_error("Variable $input got an invalid single select option: %s" % json.dumps(o, sort_keys=True), "variableMismatch")
        options.append({"id": "opt%d" % next_id(s, "option"), "name": o["name"], "color": o["color"], "description": o["description"]})
    if i["dataType"] == "SINGLE_SELECT" and not options:
        raise gql_error("Options can't be blank")
    f = {"id": "PVTF_%d" % next_id(s, "field"), "name": i["name"], "dataType": i["dataType"]}
    if i["dataType"] == "SINGLE_SELECT":
        f["options"] = options
    p["fields"].append(f)
    return {"createProjectV2Field": {"projectV2Field": field_node(f)}}


def issue_by_node(s, node_id):
    for items in s["issues"].values():
        for r in items:
            if r.get("node_id") == node_id:
                return r
    return None


def op_issue_node(s, v):
    items = s["issues"].get("%s/%s" % (v["owner"], v["name"]), [])
    row = next((i for i in items if i["number"] == v["number"]), None)
    return {"repository": {"issue": {"id": row["node_id"], "number": row["number"]} if row else None}}


def op_add_item(s, v):
    """Like GitHub: adding content that is already on the board answers with the existing item."""
    i = v["input"]
    p = find_project(s, "id", i.get("projectId"))
    issue = issue_by_node(s, i.get("contentId"))
    if p is None or issue is None:
        raise gql_error("Could not resolve to a node with the global id of %r." % (i.get("contentId") if p else i.get("projectId")), "NOT_FOUND")
    items = p.setdefault("items", [])
    it = next((x for x in items if x["content_id"] == issue["node_id"]), None)
    if it is None:
        it = {"id": "PVTI_%d" % next_id(s, "item"), "content_id": issue["node_id"], "values": {}}
        items.append(it)
    return {"addProjectV2ItemById": {"item": {"id": it["id"]}}}


def op_set_field(s, v):
    """values[<field name>] becomes the option's name (single select) or the text."""
    i = v["input"]
    p = find_project(s, "id", i.get("projectId"))
    it = next((x for x in (p or {}).get("items", []) if x["id"] == i.get("itemId")), None)
    f = next((x for x in (p or {}).get("fields", []) if x["id"] == i.get("fieldId")), None)
    if p is None or it is None or f is None:
        raise gql_error("Could not resolve the project, item or field id.", "NOT_FOUND")
    val = i.get("value") or {}
    if sorted(val) == ["singleSelectOptionId"] and f["dataType"] == "SINGLE_SELECT":
        opt = next((o for o in f["options"] if o["id"] == val["singleSelectOptionId"]), None)
        if opt is None:
            raise gql_error("The option id %r does not belong to the field %s." % (val["singleSelectOptionId"], f["name"]))
        it["values"][f["name"]] = opt["name"]
    elif sorted(val) == ["text"] and f["dataType"] == "TEXT" and isinstance(val["text"], str):
        it["values"][f["name"]] = val["text"]
    else:
        raise gql_error("The value does not fit the %s field (%s)." % (f["name"], f["dataType"]), "variableMismatch")
    return {"updateProjectV2ItemFieldValue": {"projectV2Item": {"id": it["id"]}}}


def op_add_sub_issue(s, v):
    i = v["input"]
    parent, child = issue_by_node(s, i.get("issueId")), issue_by_node(s, i.get("subIssueId"))
    if parent is None or child is None:
        raise gql_error("Could not resolve to an issue with the global id of %r." % (i.get("issueId") if parent is None else i.get("subIssueId")), "NOT_FOUND")
    subs = s.setdefault("subissues", [])
    if [parent["node_id"], child["node_id"]] in subs:
        raise gql_error("Issue may not contain duplicate sub-issues")
    if any(c == child["node_id"] for _, c in subs):
        raise gql_error("Sub issue may only have one parent")
    subs.append([parent["node_id"], child["node_id"]])
    return {"addSubIssue": {"issue": {"id": parent["node_id"]}}}


def rollup_state(contexts):
    """The state GitHub reports for a whole rollup: FAILURE if any check failed, else PENDING if any is unfinished,
    else SUCCESS (a skipped or neutral check counts as a success)."""
    failed = pending = False
    for c in contexts:
        if c.get("__typename") == "StatusContext":
            failed = failed or c.get("state") in ("FAILURE", "ERROR")
            pending = pending or c.get("state") in ("PENDING", "EXPECTED")
        else:
            done = c.get("status") == "COMPLETED" and c.get("conclusion") is not None
            pending = pending or not done
            failed = failed or (done and c["conclusion"] not in ("SUCCESS", "NEUTRAL", "SKIPPED"))
    return "FAILURE" if failed else "PENDING" if pending else "SUCCESS"


def op_pr_checks(s, v):
    pr = next((p for p in s.get("pulls", {}).get("%s/%s" % (v["owner"], v["name"]), []) if p["number"] == v["number"]), None)
    if pr is None:
        return {"repository": {"pullRequest": None}}
    first = not v.get("after")
    if first:
        n = pr["polled"] = pr.get("polled", 0) + 1
        if n - 1 < len(pr.get("before_polls", [])):
            pr.update(pr["before_polls"][n - 1])
    answer = {"id": pr["id"], "state": pr["state"], "headRefOid": pr["headRefOid"], "statusCheckRollup": None}
    if pr.get("contexts"):
        nodes, info = page_of(pr["contexts"], v.get("after"))
        answer["statusCheckRollup"] = {"state": pr.get("rollup_state") or rollup_state(pr["contexts"]), "contexts": {"totalCount": len(pr["contexts"]), "pageInfo": info, "nodes": nodes}}
    if first and pr["polled"] - 1 < len(pr.get("after_polls", [])):
        pr.update(pr["after_polls"][pr["polled"] - 1])
    return {"repository": {"pullRequest": answer}}


def op_merge_pr(s, v):
    i = v["input"]
    pr = next((p for ps in s.get("pulls", {}).values() for p in ps if p["id"] == i.get("pullRequestId")), None)
    if pr is None:
        raise gql_error("Could not resolve to a node with the global id of %r." % i.get("pullRequestId"), "NOT_FOUND")
    if i.get("mergeMethod") not in (None, "MERGE", "SQUASH", "REBASE"):
        raise gql_error("Variable $input got invalid value for mergeMethod: %r" % i.get("mergeMethod"), "variableMismatch")
    if pr["state"] != "OPEN":
        raise gql_error("Pull request is not mergeable")
    if i.get("expectedHeadOid") and i["expectedHeadOid"] != pr["headRefOid"]:
        raise gql_error("Head branch was modified. Review the latest changes and try again.")
    pr["state"] = "MERGED"
    pr["merged_with"] = i.get("mergeMethod") or "MERGE"
    pr["merged_head"] = pr["headRefOid"]
    return {"mergePullRequest": {"pullRequest": {"state": "MERGED"}}}


GRAPHQL = {
    "RepoInfo": (op_repo_info, False, None), "OwnerInfo": (op_owner_info, False, None),
    "FindProjects": (op_find_projects, False, None), "ProjectByNumber": (op_project_by_number, False, None),
    "BoardDetails": (op_board_details, False, None),
    "CreateProject": (op_create_project, True, "title"), "LinkProject": (op_link_project, True, None),
    "CreateField": (op_create_field, True, "name"),
    "IssueNode": (op_issue_node, False, None), "AddItem": (op_add_item, True, None),
    "SetField": (op_set_field, True, None), "AddSubIssue": (op_add_sub_issue, True, None),
    "PrChecks": (op_pr_checks, False, None), "MergePr": (op_merge_pr, True, None),
}


def graphql(s, body):
    query = body.get("query", "")
    m = re.match(r"\s*(query|mutation)\s+(\w+)", query)
    op = body.get("operationName") or (m.group(2) if m else "")
    root = re.search(r"\{\s*(?:\w+\s*:\s*)?(\w+)", query[query.find("{") if "{" in query else 0:])
    mutating = bool(m and m.group(1) == "mutation")
    rec = {"op": op, "kind": "graphql", "method": "POST", "path": "graphql", "mutating": mutating,
           "root": root.group(1) if mutating and root else None, "fail": None, "applied": False}
    variables = body.get("variables") or {}
    handler = GRAPHQL.get(op)
    if handler is not None and handler[2]:
        rec["name"] = (variables.get("input") or {}).get(handler[2])
    if op == "MergePr":
        rec["expectedHeadOid"] = (variables.get("input") or {}).get("expectedHeadOid")
        rec["mergeMethod"] = (variables.get("input") or {}).get("mergeMethod")
    return op, rec, (lambda: handler[0](s, variables)) if handler else None


# ---------------------------------------------------------------------------------------------
# REST
# ---------------------------------------------------------------------------------------------


def paged(items, query):
    per = min(int(query.get("per_page", "30")), 100)
    page = max(int(query.get("page", "1")), 1)
    return items[(page - 1) * per:page * per]


def parse_query(qs):
    out = {}
    for part in qs.split("&"):
        if part:
            k, _, v = part.partition("=")
            out[k] = v
    return out


def rest(s, method, path, body):
    """(op, rec, action) for a REST call; action runs the call and returns the JSON answer."""
    bare, _, qs = path.partition("?")
    query = parse_query(qs)
    cm = re.match(r"^repos/([^/]+/[^/]+)/commits/([0-9a-fA-F]+)/pulls$", bare)
    if cm and method == "GET":
        crec = {"op": "commitPulls", "kind": "rest", "method": method, "path": path, "mutating": False,
                "root": None, "fail": None, "applied": False}
        return "commitPulls", crec, lambda: s.get("commit_pulls", {}).get(cm.group(2), [])
    m = re.match(r"^repos/([^/]+/[^/]+)/(labels|milestones|issues)$", bare)
    verbs = {("GET", "labels"): "listLabels", ("POST", "labels"): "createLabel",
             ("GET", "milestones"): "listMilestones", ("POST", "milestones"): "createMilestone",
             ("GET", "issues"): "listIssues", ("POST", "issues"): "createIssue"}
    op = verbs.get((method, m.group(2))) if m else None
    rec = {"op": op or "unsupported", "kind": "rest", "method": method, "path": path, "mutating": method != "GET",
           "root": None, "fail": None, "applied": False}
    if not op:
        return rec["op"], rec, None
    slug, what = m.group(1), m.group(2)
    if method == "POST":
        rec["name"] = (body or {}).get("title" if what != "labels" else "name")

    def action():
        if slug not in s["repos"]:
            raise rest_error(404, "Not Found")
        items = s[what].setdefault(slug, [])
        if method == "GET":
            rows = items
            if what == "issues":
                rows = [i for i in items if query.get("creator") in (None, i["user"]["login"])
                        and (not query.get("since") or i.get("updated_at", i["created_at"]) >= query["since"])]  # GitHub: since= is updated time
            return paged(rows, query)
        return create_rest(s, slug, what, items, body or {})

    return op, rec, action


def create_rest(s, slug, what, items, b):
    key = "title" if what != "labels" else "name"
    name = b.get(key)
    if not isinstance(name, str) or not name.strip():
        raise rest_error(422, "Validation Failed", [{"resource": what, "code": "missing_field", "field": key}])
    if what in ("labels", "milestones") and any(i[key].lower() == name.lower() for i in items):
        raise rest_error(422, "Validation Failed", [{"resource": "Label" if what == "labels" else "Milestone", "code": "already_exists", "field": key}])
    if len(b.get("description") or "") > 100 and what == "labels":
        raise rest_error(422, "Validation Failed", [{"resource": "Label", "code": "invalid", "field": "description"}])
    if what == "labels":
        if not re.match(r"^[0-9a-fA-F]{6}$", b.get("color") or ""):
            raise rest_error(422, "Validation Failed", [{"resource": "Label", "code": "invalid", "field": "color"}])
        row = {"id": next_id(s, "label"), "name": name, "color": b["color"].lower(), "description": b.get("description") or "", "default": False}
    elif what == "milestones":
        row = {"number": next_id(s, "milestone"), "title": name, "description": b.get("description") or "",
               "due_on": b.get("due_on"), "state": "open"}
    else:
        ms = b.get("milestone")
        if ms is not None and not any(m["number"] == ms for m in s["milestones"].get(slug, [])):
            raise rest_error(422, "Validation Failed", [{"resource": "Issue", "code": "invalid", "field": "milestone"}])
        n = next_id(s, "issue")
        row = {"number": n, "id": 5000 + n, "node_id": "I_%d" % n, "html_url": "https://github.com/%s/issues/%d" % (slug, n),
               "title": name, "body": b.get("body") or "", "state": "open",
               "labels": [{"name": x} for x in b.get("labels") or []], "milestone": ms,
               "user": {"login": "tester"}, "created_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())}
    items.append(row)
    return row


# ---------------------------------------------------------------------------------------------


def porcelain(argv):
    """`gh repo view`, `gh pr view <n>` and `gh issue view <n>` with --json <fields> and -q .<field>."""
    kind, positional, fields, jq = "%s %s" % (argv[0], argv[1] if len(argv) > 1 else ""), [], None, None
    i = 2
    while i < len(argv):
        if argv[i] == "--json":
            fields = argv[i + 1].split(",")
            i += 2
        elif argv[i] in ("-q", "--jq"):
            jq = argv[i + 1]
            i += 2
        else:
            positional.append(argv[i])
            i += 1
    op = {"repo view": "repoView", "pr view": "prView", "issue view": "issueView"}.get(kind)
    s = load()
    rec = {"op": op or "unsupported", "kind": "porcelain", "method": "GET", "path": " ".join(argv), "mutating": False,
           "root": None, "fail": None, "applied": False}
    if not op:
        log(rec)
        sys.stderr.write("fake gh: unsupported command: %s\n" % " ".join(argv))
        return 1
    mode, _ = injected(s, op)
    rec["fail"] = mode
    log(rec)
    save(s)
    if mode:
        hang(mode)
        f = failure(mode)
        sys.stderr.write(f.err + "\n")
        return 1
    slug = s.get("current_repo") or next(iter(s["repos"]), "")
    if op == "repoView":
        data = {"nameWithOwner": slug}
    else:
        number = int(positional[0]) if positional and positional[0].isdigit() else -1
        rows = s["pulls" if op == "prView" else "issues"].get(slug, [])
        row = next((r for r in rows if r.get("number") == number), None)
        if row is None:
            sys.stderr.write("fake gh: no such %s #%s in %s\n" % (kind.split()[0], positional[:1], slug))
            return 1
        data = dict(row)
        if op == "issueView":
            data["state"] = str(data.get("state", "open")).upper()
    data = {k: data.get(k) for k in fields} if fields else data
    m = re.fullmatch(r"\.(\w+)", jq or "")
    if jq and not m:
        sys.stderr.write("fake gh: unsupported -q %s\n" % jq)
        return 1
    sys.stdout.write((str(data.get(m.group(1), "")) if m else json.dumps(data)) + "\n")
    return 0


def main(argv):
    if argv[:2] == ["auth", "status"]:
        print("github.com\n  Logged in to github.com account tester (fake)")
        return 0
    if argv[:1] in (["repo"], ["pr"], ["issue"]):
        return porcelain(argv)
    if not argv or argv[0] != "api":
        sys.stderr.write("fake gh: unsupported command: %s\n" % " ".join(argv))
        return 1
    method, path, use_input = "GET", None, False
    i = 1
    while i < len(argv):
        a = argv[i]
        if a in ("-X", "--method"):
            method = argv[i + 1]
            i += 2
            continue
        if a in ("-H", "--header"):
            i += 2
            continue
        if a == "--input":
            use_input = argv[i + 1] == "-"
            i += 2
            continue
        path = a
        i += 1
    raw = sys.stdin.read() if use_input else ""
    try:
        body = json.loads(raw) if raw.strip() else None
    except ValueError:
        sys.stderr.write("fake gh: the request body is not JSON\n")
        return 1
    if use_input and method == "GET" and path != "graphql":
        method = "POST"
    s = load()
    if path == "graphql":
        op, rec, action = graphql(s, body or {})
    else:
        op, rec, action = rest(s, method, path or "", body)
    mode, applied = injected(s, op)
    rec["fail"], rec["applied"] = mode, bool(mode and applied)
    log(rec)
    out, err, code = None, "", 0
    try:
        if mode and not applied:
            save(s)
            hang(mode)
            raise failure(mode)
        if action is None:
            save(s)
            raise Fail("", "fake gh: unsupported call: %s %s %s" % (op, method, path))
        result = action()
        save(s)
        if mode:
            hang(mode)
            raise failure(mode)
        out = json.dumps({"data": result} if path == "graphql" else result)
    except Fail as f:
        save(s)
        out, err, code = f.out, f.err, 1
    sys.stdout.write(out + "\n" if out else "")
    sys.stderr.write(err + "\n" if err else "")
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
