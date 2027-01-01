from pathlib import Path
import re


ROOT = Path(__file__).resolve().parents[1]


def test_pipeline_receives_submit_ticket_table():
    main = (ROOT / "main.tf").read_text()
    pipeline = main.split('module "datapipeline" {', 1)[1].split("\n}", 1)[0]
    assert re.search(r"^\s*tickets_table_name\s*=\s*module\.submit\.tickets_table_name\s*$", pipeline, re.M)
    assert re.search(r"^\s*tickets_table_arn\s*=\s*module\.submit\.tickets_table_arn\s*$", pipeline, re.M)


def test_pipeline_defines_terminal_outcome_states():
    pipeline = (ROOT / "modules/datapipeline/step_functions.tf").read_text()
    for state in ("MarkCompleted", "MarkInsufficientData", "MarkProcessingFailed", "PipelineFailed"):
        assert re.search(rf"^\s*{state}\s*=\s*\{{", pipeline, re.M)