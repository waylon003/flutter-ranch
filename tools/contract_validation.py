from copy import deepcopy
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator, FormatChecker
from openapi_spec_validator import validate
from referencing import Registry, Resource


ROOT = Path(__file__).resolve().parents[1]
SPEC_PATH = ROOT / "docs" / "03-backend-openapi-and-sync.yaml"
SPEC_URI = "https://contracts.moxton.invalid/openapi.yaml"


def load_contract():
    contract = yaml.safe_load(SPEC_PATH.read_text(encoding="utf-8"))
    validate(contract)

    if contract["openapi"] != "3.1.1":
        raise ValueError("expected OpenAPI 3.1.1")

    source_batch_id = contract["components"]["schemas"]["SourceBatchId"]
    if source_batch_id["type"] != "integer" or source_batch_id["minimum"] != 1:
        raise ValueError("SourceBatchId must be a positive integer")

    ack_item = contract["components"]["schemas"]["BoardAckInput"]["properties"]["items"]["items"]
    if set(ack_item["required"]) != {"record_id", "batch_id"}:
        raise ValueError("ACK items must require only record_id and batch_id")
    if set(ack_item["properties"]) != {"record_id", "batch_id", "payload_sha256"}:
        raise ValueError("ACK items may only contain IDs and an optional payload digest")

    return contract


def validate_instance(instance, schema_name, contract):
    schema_document = deepcopy(contract)
    schema_document["$schema"] = "https://json-schema.org/draft/2020-12/schema"
    schema_document["$id"] = SPEC_URI
    registry = Registry().with_resource(SPEC_URI, Resource.from_contents(schema_document))
    schema = {"$ref": f"{SPEC_URI}#/components/schemas/{schema_name}"}
    Draft202012Validator(schema, registry=registry, format_checker=FormatChecker()).validate(instance)


def validate_board_record(record, contract):
    validate_instance(record, "BoardRecord", contract)

    points = record["stats"]["points"]
    if sum(record["stats"]["bins"]) != points:
        raise ValueError("stats.bins must sum to stats.points")
    if sum(record["distribution"]["bins"]) != points:
        raise ValueError("distribution.bins must sum to stats.points")

    width = record["distribution"]["bin_width_um"]
    if isinstance(width, bool) or not isinstance(width, (int, float)) or width < 1 or int(width) != width:
        raise ValueError("distribution.bin_width_um must be a positive power of two")
    width = int(width)
    if width & (width - 1):
        raise ValueError("distribution.bin_width_um must be a positive power of two")


def validate_project_alignment(contract):
    product = (ROOT / "docs" / "01-v1-product-spec.md").read_text(encoding="utf-8")
    architecture = (ROOT / "docs" / "02-flutter-monorepo-arch.md").read_text(encoding="utf-8")
    openapi = SPEC_PATH.read_text(encoding="utf-8")

    for document in (product, architecture):
        for token in (
            "`batch_id`",
            "`batch_name`",
            "`payload_sha256`",
            "`retest_group`",
            "`elapsed_seconds`",
            "`2^k`",
            "`stats.points`",
            "0=standard",
            "1=fast",
            "2=detailed",
            "0=barcode",
            "1=manual",
            "2=temporary",
        ):
            if token not in document:
                raise ValueError(f"missing contract term {token} from a design document")

    if "cui_batches.id" not in product or "cui_batches.id" not in architecture:
        raise ValueError("batch_id must map to cui_batches.id in both design documents")
    if contract["components"]["schemas"]["SourceBatchId"]["type"] != "integer":
        raise ValueError("OpenAPI SourceBatchId must remain integer")
    if "retest_group" not in openapi or "elapsed_seconds" not in openapi:
        raise ValueError("OpenAPI must define the source retest fields")


def main():
    contract = load_contract()
    validate_project_alignment(contract)
    print("OpenAPI 3.1.1 contract and three-document alignment: OK")


if __name__ == "__main__":
    main()
