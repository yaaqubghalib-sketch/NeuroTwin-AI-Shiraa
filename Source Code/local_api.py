"""NEUOMA Yaqub Local API & Atomic Async IPC Worker (RC1 Portable Release).

Enforces:
- R01 P0: Blocks ALL external/recorded RTDOSE inputs at both HTTP API & CLI layers.
- R02 P0: Attaches immutable job_id, case_id, request_generation_id, parameter_snapshot,
  and publishes status/results atomically (temp file + os.replace).
- R03 P1: Removes placeholder report stub; validates real job/case identity on export.
"""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import shutil
import sys
import traceback
import uuid
import nibabel as nib
import numpy as np

DELIV = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(DELIV / "Scientific Engine"))
sys.path.insert(0, str(DELIV / "Source Code" / "sarouri_4d"))

from scientific_engine import (
    DISCLAIMER,
    SCENARIOS,
    atomic_write_json,
    run_parallel_treatment_futures,
    run_scientific_simulation,
)
from sensitivity_uq import run_sensitivity_and_uq

CONTRACTS_PATH = DELIV / "Medical Data Contracts" / "case_contracts.json"
JOBS_DIR = DELIV / "Simulation Outputs" / "live_api_jobs"
FORBIDDEN_RTDOSE_KEYS = {"external_rtdose", "external_rtdose_path", "external_rtdose_gy", "rtdose_path", "rtdose_dcm", "recorded_dose"}


def load_contracts() -> dict:
    base = json.loads(CONTRACTS_PATH.read_text(encoding="utf-8"))
    contracts = base.setdefault("cases", {})
    latest = {}
    for result_path in (DELIV / "experiments").glob("*/result.json"):
        folder = result_path.parent
        try:
            result = json.loads(result_path.read_text(encoding="utf-8"))
            if "counts" not in result or not result.get("case_id"):
                continue
            status = json.loads((folder / "status.json").read_text(encoding="utf-8"))
            if status.get("state") != "completed":
                continue
            cid = result["case_id"]
            order = (result.get("timestamp_utc", ""), folder.name)
            if cid not in latest or order > latest[cid][0]:
                latest[cid] = (order, folder, result)
        except (OSError, ValueError):
            continue
    for cid, (_, folder, result) in latest.items():
        if not result.get("parallel_futures_enabled"):
            continue
        try:
            entry = json.loads((folder / "sim_contract/contract_entry.json").read_text(encoding="utf-8"))
            if entry.get("case_id") == cid and int(entry.get("checks", {}).get("TC_voxels", 0)) > 0:
                contracts[cid] = entry
        except (OSError, ValueError):
            continue
    return base


def _assert_no_rtdose(payload: dict) -> None:
    if payload.get("kind") == "recorded_dose":
        raise PermissionError("P0 DISABLED (R01): recorded_dose is disabled in RC1.")
    for k in FORBIDDEN_RTDOSE_KEYS:
        if payload.get(k) not in (None, "", False):
            raise PermissionError(f"P0 DISABLED (R01): '{k}' external RTDOSE input is disabled in RC1.")
    params = payload.get("parameters") or {}
    for k in FORBIDDEN_RTDOSE_KEYS:
        if params.get(k) not in (None, "", False):
            raise PermissionError(f"P0 DISABLED (R01): parameter '{k}' is disabled in RC1.")


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def _import_local_case(inputs: dict, job_dir: Path, display_name: str = "") -> dict:
    """Minimal local NIfTI import reused from case_registry.py (research only, no segmentation inference)."""
    modalities = ("t1", "t1ce", "t2", "flair")
    if not isinstance(display_name, str) or len(display_name) > 64 or any(ord(c) < 32 for c in display_name):
        raise ValueError("Use a one-line de-identified case label of at most 64 characters")
    if not isinstance(inputs, dict) or not {"t1"}.issubset(inputs) or not set(inputs).issubset(modalities):
        raise ValueError("Choose a T1 NIfTI and any other registered modalities")
    cid = "local-" + str(uuid.uuid4())
    cases_root = DELIV / "data" / "imported_cases"
    target = cases_root / cid
    stage = job_dir / "case_import"
    if stage.exists():
        shutil.rmtree(stage)
    stage.mkdir(parents=True, exist_ok=False)
    affine, shape, found = None, None, {}
    try:
        for key in modalities:
            if key not in inputs:
                continue
            f = Path(inputs[key])
            if not f.is_absolute() or str(f).startswith("\\\\") or not f.is_file() or not f.name.lower().endswith((".nii", ".nii.gz")):
                raise ValueError(f"{key}: select a local NIfTI file")
            original = nib.load(str(f))
            if len(original.shape) != 3 or np.prod(original.shape) > 20_000_000 or min(original.shape) < 3:
                raise ValueError(f"{key}: unsupported volume dimensions")
            img = nib.as_closest_canonical(original, enforce_diag=True)
            if not np.isfinite(img.affine).all() or not np.allclose(img.affine[:3, :3], np.eye(3), atol=1e-5, rtol=0):
                raise ValueError(f"{key}: expected a registered axis-aligned 1 mm grid")
            if affine is None:
                affine, shape = img.affine, img.shape
            elif shape != img.shape or not np.allclose(img.affine, affine, atol=1e-5, rtol=0):
                raise ValueError(f"{key}: MRI dimensions or affine differ from T1")
            a = img.get_fdata(dtype=np.float64)
            if not np.isfinite(a).all() or not np.any(a > 0):
                raise ValueError(f"{key}: empty or nonfinite image")
            lo, hi = np.percentile(a[a > 0], (0.5, 99.5))
            if hi <= lo:
                raise ValueError(f"{key}: MRI signal range is empty")
            np.ascontiguousarray(np.clip((a - lo) / (hi - lo) * 255.0, 0, 255), dtype=np.uint8).tofile(stage / f"{key}.u8")
            clean = nib.Nifti1Image(a, affine)
            nib.save(clean, str(stage / f"{key}.nii.gz"))
            found[key] = {"source_sha256": _sha256_file(f)}
        center = nib.affines.apply_affine(affine, (np.array(shape) - 1) / 2.0)
        res = {
            "contract": 1,
            "case_id": cid,
            "kind": "imported",
            "dataset": "Local research NIfTI",
            "display_name": display_name.strip() or f"Local MRI {cid[6:14]}",
            "modalities": list(found),
            "inputs": found,
            "shape": list(shape),
            "affine": affine.tolist(),
            "center_ras": center.tolist(),
            "inference_ready": (set(found) == set(modalities) and tuple(shape) == (240, 240, 155)),
        }
        atomic_write_json(stage / "case.json", res)
        cases_root.mkdir(parents=True, exist_ok=True)
        stage.rename(target)
        return res
    finally:
        if stage.exists() and stage.resolve().is_relative_to(job_dir.resolve()):
            shutil.rmtree(stage)


def prepare_case(case_id: str, job_dir: Path) -> dict:
    if not case_id.startswith("local-") or str(uuid.UUID(case_id[6:])) != case_id[6:]:
        raise ValueError("Invalid imported case identifier")
    root = DELIV / "data/imported_cases" / case_id
    case = json.loads((root / "case.json").read_text())
    modalities = ("t1", "t1ce", "t2", "flair")
    if set(case["modalities"]) != set(modalities):
        raise ValueError("T1, T1CE, T2 and FLAIR are required")
    images = {m: nib.load(root / (m + ".nii.gz")) for m in modalities}
    base = images["t1"]
    target = np.array([240, 240, 155])
    shape = np.array(base.shape)
    support = np.zeros(base.shape, dtype=bool)
    for image in images.values():
        if image.shape != base.shape or not np.array_equal(image.affine, base.affine) or not np.array_equal(image.affine[:3, :3], np.eye(3)):
            raise ValueError("Preparation requires a common axis-aligned RAS grid with 1 mm spacing")
        support |= np.asarray(image.dataobj) != 0
    if np.array_equal(shape, target):
        case.setdefault("preparation", dict(method="unchanged model grid",
            source_shape=shape.tolist(), model_shape=shape.tolist(),
            model_to_source_offset=[0, 0, 0], source_affine=base.affine.tolist(),
            model_affine=base.affine.tolist()))
        return case
    coords = np.where(support)
    low = np.array([x.min() for x in coords])
    high = np.array([x.max() + 1 for x in coords])
    span = high - low
    if np.any(span > target):
        # Strict extension for this registered OpenNeuro geometry only.
        if tuple(shape) == (182, 218, 182) and np.all(span <= [240, 240, 182]):
            target = np.array([240, 240, 182])
        else:
            raise ValueError(f"MRI only: nonzero support {span.tolist()} exceeds supported grid; cropping would remove signal.")
    offset = np.clip((shape-target)//2, high-target, low)
    begin = np.maximum(offset, 0)
    end = np.minimum(offset+target, shape)
    take = tuple(slice(int(a), int(b)) for a,b in zip(begin,end))
    put = tuple(slice(int(a), int(b)) for a,b in zip(begin-offset,end-offset))
    affine = base.affine.copy()
    affine[:3,3] = nib.affines.apply_affine(base.affine, offset)
    inputs = {}
    verified = {}
    for key,image in images.items():
        original = np.asarray(image.dataobj)
        result = np.zeros(tuple(target), dtype=original.dtype)
        result[put] = original[take]
        restored = np.zeros_like(original)
        restored[take] = result[put]
        if not np.array_equal(restored,original):
            raise ValueError(f"{key}: preparation would alter source values")
        inputs[key] = str(job_dir / (key + ".nii.gz"))
        nib.save(nib.Nifti1Image(result,affine),inputs[key])
        verified[key] = int(np.count_nonzero(original))
    prepared = _import_local_case(inputs,job_dir,case["display_name"][:53]+" (prepared)")
    prepared["preparation"] = dict(method="integer crop and zero pad", source_case_id=case_id,
        source_shape=shape.tolist(), model_shape=target.tolist(), model_to_source_offset=offset.tolist(),
        source_affine=base.affine.tolist(), model_affine=affine.tolist(), preserved_nonzero_voxels=verified)
    if tuple(target) == (240, 240, 182):
        prepared["preparation"]["method"] = "integer zero pad extended grid"
        prepared["inference_ready"] = True
    atomic_write_json(DELIV/"data/imported_cases"/prepared["case_id"]/"case.json",prepared)
    return prepared


def execute_job(payload: dict, job_dir: Path) -> dict:
    """Execute one local scientific job with immutable case/job/generation provenance."""
    _assert_no_rtdose(payload)
    kind = payload.get("kind", "simulate")
    job_id = str(payload.get("job_id") or str(uuid.uuid4()))
    gen_id = int(payload.get("request_generation_id", 0))
    job_dir.mkdir(parents=True, exist_ok=True)

    if kind == "prepare_case":
        return prepare_case(payload["case_id"], job_dir)

    if kind == "import_case":
        res = _import_local_case(payload.get("modalities"), job_dir, payload.get("display_name", ""))
        res["job_id"] = job_id
        res["request_generation_id"] = gen_id
        res["timestamp_utc"] = datetime.now(timezone.utc).isoformat()
        res["research_only_warning"] = DISCLAIMER
        res["clinical_use"] = False
        return res

    if kind == "inference":
        cid = str(payload.get("case_id") or "")
        cdir = DELIV / "data" / "imported_cases" / cid
        cjson = cdir / "case.json"
        if not cjson.exists():
            raise ValueError(f"Unknown imported case_id for inference: {cid}")
        cdesc = json.loads(cjson.read_text(encoding="utf-8"))
        grid = tuple(cdesc.get("shape", []))
        prep = cdesc.get("preparation") or {}
        extended = (grid == (240, 240, 182)
                    and prep.get("method") == "integer zero pad extended grid"
                    and tuple(prep.get("source_shape", [])) == (182, 218, 182)
                    and tuple(prep.get("model_shape", [])) == grid)
        if set(cdesc.get("modalities", [])) != {"t1", "t1ce", "t2", "flair"} or (grid != (240, 240, 155) and not extended):
            raise ValueError("EMA1000 requires four aligned 1 mm sequences on a validated inference grid.")
        ema_root = DELIV / "Source Code" / "ema1000_model"
        if str(ema_root) not in sys.path:
            sys.path.insert(0, str(ema_root))
        from inference import run_inference
        mri_paths = {m: cdir / f"{m}.nii.gz" for m in ("t1ce", "t1", "t2", "flair")}
        weights_p = ema_root / "model" / "ema1000.pt"
        config_p = ema_root / "model" / "inference.json"
        ema_out = job_dir / "ema1000_out"
        import torch
        ckpt = torch.load(str(weights_p), map_location="cpu", weights_only=False)
        use_weights = weights_p
        if isinstance(ckpt, dict) and "ema" not in ckpt:
            use_weights = job_dir / "ema_wrapped.pt"
            torch.save({"ema": ckpt}, str(use_weights))
        run_inference(mri_paths, use_weights, config_p, ema_out, device="auto", case_id=cid, model_version="NeuroTwin-V2-18E-EMA1000", expected_shape=grid)
        shutil.copy2(ema_out / "combined_ras.nii.gz", job_dir / "combined_ras.nii.gz")
        comb_img = nib.load(str(job_dir / "combined_ras.nii.gz"))
        comb_arr = np.ascontiguousarray(np.asarray(comb_img.dataobj, dtype=np.uint8))
        comb_arr.tofile(job_dir / "combined.u8")
        counts = {
            "WT": int(np.count_nonzero(comb_arr > 0)),
            "TC": int(np.count_nonzero(np.isin(comb_arr, (1, 4)))),
            "ET": int(np.count_nonzero(comb_arr == 4)),
        }
        # Auto-chain to Sarouri 3D engine + Spatial QA
        sar_root = DELIV / "Source Code" / "sarouri_4d"
        if str(sar_root) not in sys.path:
            sys.path.insert(0, str(sar_root))
        from src.geometry.mesh_builder import export_unified_case
        from src.geometry.spatial_qa import run_spatial_qa_checks

        sar_out = job_dir / "sarouri_3d"
        sar_qa_passed = False
        pf_enabled = False
        sar_error = ""
        try:
            mod_map = {"T1": str(cdir / "t1.nii.gz"), "T1c": str(cdir / "t1ce.nii.gz"), "T2": str(cdir / "t2.nii.gz"), "FLAIR": str(cdir / "flair.nii.gz")}
            if counts["WT"] == 0:
                raise ValueError("EMA1000 returned an empty tumor mask")
            meta = export_unified_case(
                case_id=cid,
                modality_paths=mod_map,
                mask_path=str(job_dir / "combined_ras.nii.gz"),
                out_dir=str(sar_out),
                scheme="brats2021",
                dataset_version="BraTS2021",
                data_source="EMA1000_UI_AutoChain",
                mask_type="AI segmentation (EMA1000)",
            )
            aff = np.array(meta["spatial_transforms"]["affine_ras_4x4"], dtype=np.float64)
            shp = tuple(meta["spatial_transforms"]["shape"])
            ctr = np.array(meta["spatial_transforms"]["brain_center_ras_mm"], dtype=np.float64)
            qa = run_spatial_qa_checks(aff, shp, ctr, scale=0.01)
            sar_qa_passed = bool(qa.get("all_spatial_qa_passed", False))
            if not sar_qa_passed:
                sar_error = "Spatial QA failed after Sarouri 3D reconstruction"
            elif not (sar_out / "meshes" / "twin_combined.glb").exists():
                sar_error = "Sarouri 3D mesh twin_combined.glb missing"
            elif counts["TC"] == 0:
                sar_error = "TC is empty; simulation is unavailable"
            else:
                sim_dir = job_dir / "sim_contract"
                sim_dir.mkdir(parents=True, exist_ok=True)
                tc_d = np.isin(comb_arr, (1, 4)).astype(np.uint8)
                nib.save(nib.Nifti1Image(tc_d, comb_img.affine), str(sim_dir / "TC_enforced_ras.nii.gz"))
                sup = np.zeros(comb_arr.shape, dtype=bool)
                for m in ("t1", "t1ce", "t2", "flair"):
                    sup |= (np.asarray(nib.load(str(cdir / f"{m}.nii.gz")).dataobj) != 0)
                nib.save(nib.Nifti1Image(sup.astype(np.uint8), comb_img.affine), str(sim_dir / "brain_support_ras.nii.gz"))
                shutil.copy2(cdir / "t1.nii.gz", sim_dir / f"{cid}_t1_ras.nii.gz")
                contract_entry = {
                    "case_id": cid,
                    "display_name": cdesc.get("display_name", cid),
                    "shape": list(shp),
                    "spacing_mm": [1.0, 1.0, 1.0],
                    "orientation": ["R", "A", "S"],
                    "affine": aff.tolist(),
                    "paths": {
                        "TC": str((sim_dir / "TC_enforced_ras.nii.gz").relative_to(DELIV).as_posix()),
                        "brain_support": str((sim_dir / "brain_support_ras.nii.gz").relative_to(DELIV).as_posix()),
                        "t1": str((sim_dir / f"{cid}_t1_ras.nii.gz").relative_to(DELIV).as_posix()),
                    },
                    "checks": {"TC_voxels": int(np.sum(tc_d))},
                }
                atomic_write_json(sim_dir / "contract_entry.json", contract_entry)
                pf_enabled = True
        except Exception as exc:
            sar_error = str(exc)

        return {
            "case_id": cid,
            "experiment_id": job_dir.name,
            "job_id": job_id,
            "request_generation_id": gen_id,
            "model_version": "NeuroTwin-V2-18E-EMA1000",
            "weights_sha256": _sha256_file(weights_p),
            "config_sha256": _sha256_file(config_p),
            "combined_ras_sha256": _sha256_file(job_dir / "combined_ras.nii.gz"),
            "counts": counts,
            "sarouri_qa_passed": sar_qa_passed,
            "parallel_futures_enabled": pf_enabled,
            "sarouri_error": sar_error,
            "sarouri_3d_dir": str(sar_out),
            "runtime_seconds": 0.0,
            "timestamp_utc": datetime.now(timezone.utc).isoformat(),
            "research_only_warning": DISCLAIMER,
            "clinical_use": False,
        }

    contracts = load_contracts()
    case_id = payload.get("case_id")
    if not case_id or case_id not in contracts["cases"]:
        raise ValueError(f"Unknown or missing case_id: {case_id}")
    case_entry = contracts["cases"][case_id]
    params = payload.get("parameters") or {}

    if kind == "simulate":
        scenario = payload.get("scenario", "resection_combined")
        res = run_scientific_simulation(
            case_entry,
            scenario=scenario,
            params_dict=params,
            out_dir=job_dir,
            build_glbs=bool(payload.get("build_glbs", True)),
            job_id=job_id,
            request_generation_id=gen_id,
        )
    elif kind == "parallel_futures":
        scenarios = tuple(payload.get("scenarios") or ("baseline", "chemo", "radiation", "resection_combined"))
        res = run_parallel_treatment_futures(
            case_entry,
            scenarios=scenarios,
            params_dict=params,
            out_dir=job_dir,
            build_glbs=bool(payload.get("build_glbs", True)),
            job_id=job_id,
            request_generation_id=gen_id,
        )
    elif kind == "sensitivity_uq":
        res = run_sensitivity_and_uq(case_entry, out_dir=job_dir)
        res["job_id"] = job_id
        res["request_generation_id"] = gen_id
    else:
        raise ValueError(f"Unsupported job kind in RC1: {kind}")

    res["timestamp_utc"] = datetime.now(timezone.utc).isoformat()
    res["research_only_warning"] = DISCLAIMER
    res["clinical_use"] = False
    return res


def validate_and_export_result(result_obj: dict, expected_case_id: str, expected_job_id: str | None, out_path: Path) -> dict:
    """Enforce case_id + job_id identity before writing exported report (R02)."""
    actual_case = result_obj.get("case_id")
    actual_job = result_obj.get("job_id")
    if actual_case != expected_case_id:
        raise ValueError(f"Case identity mismatch on export: expected {expected_case_id}, got {actual_case}")
    if expected_job_id and actual_job != expected_job_id:
        raise ValueError(f"Job identity mismatch on export: expected {expected_job_id}, got {actual_job}")
    export_payload = {
        "export_verified_case_id": actual_case,
        "export_verified_job_id": actual_job,
        "request_generation_id": result_obj.get("request_generation_id", 0),
        "result_provenance": result_obj.get("result_provenance", {}),
        "clinical_use": False,
        "contract": result_obj,
    }
    atomic_write_json(out_path, export_payload)
    return {"export_path": str(out_path), "case_id": actual_case, "job_id": actual_job, "clinical_use": False}


class _APIHandler(BaseHTTPRequestHandler):
    def _send(self, code: int, obj: dict) -> None:
        raw = json.dumps(obj, ensure_ascii=False, indent=2).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def log_message(self, format, *args):
        return

    def do_GET(self):
        if self.path == "/health":
            self._send(200, {
                "status": "ok",
                "engine": "NEUOMA_Yaqub_Scientific_RC1",
                "rtdose_enabled": False,
                "clinical_use": False,
            })
        elif self.path == "/cases":
            c = load_contracts()
            self._send(200, {"cases": list(c["cases"].keys()), "details": c["cases"]})
        elif self.path == "/scenarios":
            self._send(200, {"scenarios": list(SCENARIOS.keys())})
        else:
            self._send(404, {"error": "Not found"})

    def do_POST(self):
        try:
            n = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(n).decode("utf-8")) if n > 0 else {}
            _assert_no_rtdose(body)
            job_id = str(body.get("job_id") or str(uuid.uuid4()))
            body["job_id"] = job_id
            job_dir = JOBS_DIR / job_id

            if self.path == "/simulate":
                body["kind"] = "simulate"
            elif self.path == "/parallel_futures":
                body["kind"] = "parallel_futures"
            elif self.path == "/sensitivity_uq":
                body["kind"] = "sensitivity_uq"
            elif self.path == "/export_report":
                # R03: Reject stub exports; require verified completed job_id + matching case_id
                exp_case = body.get("case_id", "")
                res_file = JOBS_DIR / job_id / "result.json"
                if not res_file.exists():
                    self._send(404, {"error": f"No completed job result found for job_id={job_id}"})
                    return
                res_obj = json.loads(res_file.read_text(encoding="utf-8"))
                out_file = DELIV / "Simulation Outputs" / "exported_reports" / f"export_{exp_case}_{job_id}.json"
                rep = validate_and_export_result(res_obj, exp_case, job_id, out_file)
                self._send(200, rep)
                return
            else:
                self._send(404, {"error": "Unknown endpoint"})
                return

            res = execute_job(body, job_dir)
            atomic_write_json(job_dir / "result.json", res)
            atomic_write_json(job_dir / "status.json", {"state": "completed", "job_id": job_id, "case_id": res["case_id"], "result": "result.json"})
            self._send(200, res)
        except PermissionError as exc:
            self._send(403, {"error": str(exc)})
        except Exception as exc:
            self._send(400, {"error": str(exc)})


def run_cli_job(job_json: Path) -> None:
    folder = job_json.resolve().parent
    status_p = folder / "status.json"
    payload = json.loads(job_json.read_text(encoding="utf-8-sig"))
    jid = str(payload.get("job_id") or str(uuid.uuid4()))
    cid = str(payload.get("case_id") or "")
    gen = int(payload.get("request_generation_id", 0))
    atomic_write_json(status_p, {"state": "running", "job_id": jid, "case_id": cid, "request_generation_id": gen})
    try:
        payload["job_id"] = jid
        res = execute_job(payload, folder)
        atomic_write_json(folder / "result.json", res)
        atomic_write_json(status_p, {"state": "completed", "job_id": jid, "case_id": res["case_id"], "request_generation_id": gen, "result": "result.json"})
    except Exception as exc:
        (folder / "error.log").write_text(traceback.format_exc(), encoding="utf-8")
        atomic_write_json(status_p, {"state": "failed", "job_id": jid, "case_id": cid, "request_generation_id": gen, "message": str(exc)})
        raise


def main():
    parser = argparse.ArgumentParser(description="NEUOMA Yaqub Local Scientific API / Async Worker (RC1)")
    parser.add_argument("--serve", action="store_true", help="Start threaded HTTP server on 127.0.0.1")
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--job", type=Path, help="Run single async job JSON for Godot IPC")
    args = parser.parse_args()

    if args.job:
        run_cli_job(args.job)
    elif args.serve:
        srv = ThreadingHTTPServer(("127.0.0.1", args.port), _APIHandler)
        print(f"NEUOMA RC1 Local API listening on http://127.0.0.1:{args.port}", flush=True)
        srv.serve_forever()
    else:
        parser.print_help()


if __name__ == "__main__":
    main()
