"""从仓库 OpenAPI 生成嵌入 Go 的云端契约，依赖 tools/requirements-contract.txt 中的 PyYAML。"""

import hashlib
import json
from pathlib import Path

import yaml


def generate():
    here = Path(__file__).resolve().parent
    source = (here.parents[2] / "docs/03-backend-openapi-and-sync.yaml").read_bytes()
    doc = yaml.safe_load(source)
    result = {
        "$schema": doc["jsonSchemaDialect"],
        "components": doc["components"],
        "operations": {},
        "source_sha256": hashlib.sha256(source).hexdigest(),
        "routes": [],
        "responses": {},
    }
    for path, item in doc["paths"].items():
        if any("{device_host}" in server["url"] for server in item.get("servers", [])):
            continue
        for method, op in item.items():
            if method not in {"get", "post", "put", "delete", "patch"}:
                continue
            name = op["operationId"]
            if "requestBody" in op:
                content = op["requestBody"]["content"]
                body = content["application/x-www-form-urlencoded" if name == "appleCallback" else "application/json"]
                result["operations"][name] = body["schema"]
            statuses = {}
            for status, response in op["responses"].items():
                if status == "default":
                    continue
                statuses[status] = ""
                if "content" in response:
                    media = "application/json" if "application/json" in response["content"] else "text/csv"
                    key = name + "_" + status
                    statuses[status] = key
                    result["responses"][key] = response["content"][media]["schema"]
            route = {
                "method": method.upper(), "path": path, "operation": name, "responses": statuses,
            }
            if path.startswith("/api/admin/v1/"):
                route["has_body"] = "requestBody" in op
                if op["security"]:
                    assert op["security"] == [{"AdminBearer": []}] and op["x-admin-roles"]
                    route["admin_roles"] = op["x-admin-roles"]
                else:
                    assert name in {"adminLogin", "adminRefresh", "adminMfaEmail", "adminMfaVerify"}
            result["routes"].append(route)
    data = json.dumps(result, ensure_ascii=False, separators=(",", ":"))
    here.joinpath("schemas.json").write_bytes(data.encode("utf-8") + b"\n")


if __name__ == "__main__":
    generate()
