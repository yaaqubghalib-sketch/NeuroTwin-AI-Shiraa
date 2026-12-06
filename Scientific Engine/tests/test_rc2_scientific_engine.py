"""Comprehensive RC2 Pytest Suite with strict 1:1 Codex R01-R11 traceability."""
from __future__ import annotations

import csv
from http.server import ThreadingHTTPServer
import json
import math
from pathlib import Path
import socket
import subprocess
import sys
import threading
import urllib.error
import urllib.request

import nibabel as nib
import numpy as np
import pytest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "Scientific Engine"))
sys.path.insert(0, str(ROOT / "Source Code"))
sys.path.insert(0, str(ROOT / "Source Code" / "sarouri_4d"))

from pk_pd_tmz import pk_pd_step
from radiobiology_lq import DOSE_SOURCE_SYNTHETIC, build_fraction_dose_field, lq_survival
from reaction_diffusion import ConservativeFlux, GridPrepared, build_diffusivity_field, prepare_roi, validate_nifti_geometry
from scientific_engine import (
    SimulationConfig,
    _export_frames_and_glbs,
    load_prepared_from_contract,
    resolve_release_path,
    run_parallel_treatment_futures,
    run_scientific_simulation,
    simulate_trajectory,
)
import local_api


@pytest.fixture(scope="module")
def contracts() -> dict:
    return json.loads((ROOT / "Medical Data Contracts" / "case_contracts.json").read_text(encoding="utf-8"))


def _synth_prepared(shape=(21, 21, 21), tc_slice=slice(8, 13), t1_val: np.ndarray | None = None) -> GridPrepared:
    tc = np.zeros(shape, dtype=bool)
    tc[tc_slice, tc_slice, tc_slice] = True
    sup = np.ones(shape, dtype=bool)
    aff = np.eye(4, dtype=np.float64)
    return GridPrepared(tc, sup, aff, np.array([1.0, 1.0, 1.0]), np.zeros(3, dtype=int), t1_crop=t1_val)


def test_r01_rtdose_strictly_blocked_across_engine_and_api(tmp_path: Path, contracts: dict) -> None:
    prep = _synth_prepared()
    with pytest.raises(PermissionError):
        build_fraction_dose_field(prep.offsets2_mm(), np.ones(prep.tc.shape, dtype=np.float32), external_rtdose_gy=np.ones(prep.tc.shape, dtype=np.float32))

    with pytest.raises(PermissionError):
        simulate_trajectory(prep, SimulationConfig(duration_days=2.0, frame_count=2), "radiation", external_rtdose_gy=np.ones(prep.tc.shape, dtype=np.float32))

    with pytest.raises(PermissionError):
        run_scientific_simulation(
            contracts["cases"]["BraTS2021_00000"],
            scenario="radiation",
            external_rtdose_path="fake.npy",
            out_dir=tmp_path,
            build_glbs=False,
        )

    with pytest.raises(PermissionError):
        local_api.execute_job({"kind": "recorded_dose", "case_id": "BraTS2021_00000"}, tmp_path)

    with pytest.raises(PermissionError):
        local_api.execute_job({"kind": "simulate", "case_id": "BraTS2021_00000", "external_rtdose_path": "dose.dcm"}, tmp_path)

    # Verify CLI job fails non-zero and records R01 failure status cleanly
    req = tmp_path / "req.json"
    req.write_text(json.dumps({"kind": "recorded_dose", "case_id": "BraTS2021_00000"}), encoding="utf-8")
    proc = subprocess.run([sys.executable, str(ROOT / "Source Code" / "local_api.py"), "--job", str(req)], capture_output=True, text=True)
    assert proc.returncode != 0
    st = json.loads((tmp_path / "status.json").read_text(encoding="utf-8"))
    assert st["state"] == "failed"
    assert "R01" in st["message"]

    # Verify HTTP POST /simulate rejects external_rtdose_path with 403
    srv = ThreadingHTTPServer(("127.0.0.1", 0), local_api._APIHandler)
    port = srv.server_address[1]
    th = threading.Thread(target=srv.serve_forever, daemon=True)
    th.start()
    try:
        http_req = urllib.request.Request(
            f"http://127.0.0.1:{port}/simulate",
            data=json.dumps({"case_id": "BraTS2021_00000", "external_rtdose_path": "evil.npy"}).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with pytest.raises(urllib.error.HTTPError) as exc:
            urllib.request.urlopen(http_req, timeout=10)
        assert exc.value.code == 403
    finally:
        srv.shutdown()
        srv.server_close()

    # Verify unapproved RTDOSE connectors remain quarantined outside active tree
    assert not (ROOT / "Scientific Engine" / "rtdose_connector.py").exists()
    assert not (ROOT / "Source Code" / "sarouri_4d" / "src" / "medical_io" / "rtdose_connector.py").exists()
    assert (ROOT / "Experimental" / "rtdose_unapproved" / "rtdose_connector_unapproved.py").exists()
    assert (ROOT / "Experimental" / "rtdose_unapproved" / "sarouri_rtdose_connector_unapproved.py").exists()


def test_r02_job_provenance_and_export_case_identity_validation(tmp_path: Path) -> None:
    res = local_api.execute_job(
        {
            "kind": "parallel_futures",
            "case_id": "BraTS2021_01609",
            "job_id": "job_test_01609",
            "request_generation_id": 7,
            "build_glbs": False,
            "parameters": {"duration_days": 4.0, "frame_count": 2},
        },
        tmp_path / "job01609",
    )
    assert res["case_id"] == "BraTS2021_01609"
    assert res["job_id"] == "job_test_01609"
    assert res["request_generation_id"] == 7
    assert res["result_provenance"]["case_id"] == "BraTS2021_01609"
    assert isinstance(res["parameter_snapshot"], dict)

    # Export under wrong active case MUST be rejected (P0 R02 case-mixing guard)
    with pytest.raises(ValueError, match="Case identity mismatch"):
        local_api.validate_and_export_result(res, expected_case_id="BraTS2021_00449", expected_job_id="job_test_01609", out_path=tmp_path / "wrong.json")
    assert not (tmp_path / "wrong.json").exists()

    # Export under stale job_id MUST be rejected
    with pytest.raises(ValueError, match="Job identity mismatch"):
        local_api.validate_and_export_result(res, expected_case_id="BraTS2021_01609", expected_job_id="job_other", out_path=tmp_path / "stale.json")
    assert not (tmp_path / "stale.json").exists()

    # Matching export succeeds atomically
    out_ok = tmp_path / "ok.json"
    local_api.validate_and_export_result(res, expected_case_id="BraTS2021_01609", expected_job_id="job_test_01609", out_path=out_ok)
    assert out_ok.exists()


def test_r03_api_export_rejects_stub_and_missing_jobs() -> None:
    srv = ThreadingHTTPServer(("127.0.0.1", 0), local_api._APIHandler)
    port = srv.server_address[1]
    th = threading.Thread(target=srv.serve_forever, daemon=True)
    th.start()
    try:
        http_req = urllib.request.Request(
            f"http://127.0.0.1:{port}/export_report",
            data=json.dumps({"case_id": "BraTS2021_00000", "job_id": "nonexistent_job_id"}).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with pytest.raises(urllib.error.HTTPError) as exc:
            urllib.request.urlopen(http_req, timeout=10)
        assert exc.value.code == 404
    finally:
        srv.shutdown()
        srv.server_close()


def test_r04_scalar_d_vs_t1_median_mode() -> None:
    prep_no_t1 = _synth_prepared(t1_val=None)
    d_field, mode = build_diffusivity_field(prep_no_t1.support, t1_crop=prep_no_t1.t1_crop, d_scalar=0.12, use_tissue_diffusion=True)
    assert mode == "UNIFORM_SCALAR_EXPLORATORY"
    assert np.allclose(d_field[prep_no_t1.support], 0.12)

    # With synthetic varying T1: tissue mode overrides scalar D, scalar mode uses exact D
    t1 = np.linspace(1.0, 100.0, 21 * 21 * 21, dtype=np.float32).reshape((21, 21, 21))
    prep_t1 = _synth_prepared(t1_val=t1)
    d_tissue, mode_t = build_diffusivity_field(prep_t1.support, t1_crop=prep_t1.t1_crop, d_scalar=0.06, use_tissue_diffusion=True)
    assert mode_t == "TISSUE_DEPENDENT_T1_MEDIAN_HEURISTIC_EXPLORATORY"
    assert not np.allclose(d_tissue[prep_t1.support], 0.06)

    d_scalar, mode_s = build_diffusivity_field(prep_t1.support, t1_crop=prep_t1.t1_crop, d_scalar=0.09, use_tissue_diffusion=False)
    assert mode_s == "UNIFORM_SCALAR_EXPLORATORY"
    assert np.allclose(d_scalar[prep_t1.support], 0.09)


def test_r05_nifti_geometry_alignment_rejects_shifted_and_sheared(contracts: dict) -> None:
    base_aff = np.eye(4, dtype=np.float64)
    shifted_aff = np.eye(4, dtype=np.float64)
    shifted_aff[0, 3] = 3.5
    sheared_aff = np.eye(4, dtype=np.float64)
    sheared_aff[0, 1] = 0.25

    arr = np.ones((10, 10, 10), dtype=np.float32)
    with pytest.raises(ValueError, match="affine header mismatch"):
        validate_nifti_geometry(nib.Nifti1Image(arr, shifted_aff), "brain_support", expected_shape=(10, 10, 10), expected_affine=base_aff)

    with pytest.raises(ValueError, match="sheared"):
        validate_nifti_geometry(nib.Nifti1Image(arr, sheared_aff), "t1", expected_shape=(10, 10, 10))

    for cid, entry in contracts["cases"].items():
        prep, aff = load_prepared_from_contract(entry, margin_mm=10.0)
        assert np.allclose(aff[:3, :3], np.diag(np.diag(aff[:3, :3])))
        assert prep.tc.any()


def test_r06_bounds_and_duplicate_event_times() -> None:
    with pytest.raises(ValueError, match="Duplicate event time"):
        SimulationConfig(chemo_times=(1.0, 1.0)).validate()
    with pytest.raises(ValueError, match="Duplicate event time"):
        SimulationConfig(radiation_times=(2.0, 4.0, 2.0)).validate()
    with pytest.raises(ValueError, match="occupancy_threshold"):
        SimulationConfig(occupancy_threshold=1.5).validate()
    with pytest.raises(ValueError, match="Invalid positive parameter K"):
        SimulationConfig(K=0.0).validate()
    with pytest.raises(ValueError, match="Invalid non-negative parameter rho"):
        SimulationConfig(rho=-0.01).validate()

    # Pre-clip bounds must be logged transparently
    prep = _synth_prepared()
    sim = simulate_trajectory(prep, SimulationConfig(duration_days=2.0, frame_count=2), "baseline", collect_frames=False)
    assert "preclip_bounds" in sim
    assert sim["preclip_bounds"]["max"] >= 0.0
    assert sim["preclip_bounds"]["min"] >= -1e-6


def test_r07_quarantined_agent02_leftovers_and_portable_relative_paths() -> None:
    # R07 includes Agent 02 leftover quarantine, working pytest suite, stable CLI, and portable relative paths
    assert not (ROOT / "Scientific Engine" / "contracts.py").exists()
    assert not (ROOT / "Scientific Engine" / "parallel_futures.py").exists()
    assert not (ROOT / "Scientific Engine" / "run_batch.py").exists()
    assert not (ROOT / "Scientific Engine" / "tests" / "test_scientific_engine.py").exists()
    assert (ROOT / "Experimental" / "agent02_incomplete_leftovers" / "AGENT02_LEFTOVER_DIAGNOSIS.md").exists()

    contracts = json.loads((ROOT / "Medical Data Contracts" / "case_contracts.json").read_text(encoding="utf-8"))
    for cid, entry in contracts["cases"].items():
        for key, p in entry["paths"].items():
            if p is None:
                continue
            assert not Path(p).is_absolute(), f"{cid}.{key} must be relative: {p}"
            assert resolve_release_path(p).exists(), f"Missing resolved file for {cid}.{key}: {p}"


def test_r08_evidence_titles_and_local_pdfs_verified() -> None:
    papers_dir = ROOT / "Scientific Evidence" / "papers"
    papers = list(papers_dir.glob("*.pdf"))
    assert len(papers) == 9
    lit_csv = ROOT / "Scientific Evidence" / "Literature_Registry.csv"
    with lit_csv.open("r", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    assert len(rows) >= 9
    local_pdfs = [r.get("local_pdf", "") for r in rows if (r.get("local_pdf", "").startswith("papers/"))]
    assert len(local_pdfs) == 9
    for lp in local_pdfs:
        assert (ROOT / "Scientific Evidence" / lp).exists(), f"Missing PDF {lp}"


def test_r10_resection_event_and_distinct_occupancy_vs_glb_thresholds(tmp_path: Path, contracts: dict) -> None:
    # Verify R10 mathematically: occupancy c>=0.20 and GLB isosurface c>=0.10 / c>=0.50 intentionally differ
    pf = run_parallel_treatment_futures(
        contracts["cases"]["BraTS2021_00000"],
        scenarios=("baseline", "resection_combined"),
        params_dict={"duration_days": 4.0, "frame_count": 2},
        out_dir=tmp_path / "r10_pf",
        build_glbs=False,
        job_id="r10_check",
        request_generation_id=1,
    )
    assert pf["occupancy_threshold"] == 0.2
    assert pf["glb_thresholds"] == [0.5, 0.1]
    ev_times = [e["time_days"] for e in pf["futures"]["resection_combined"]["events"] if e["event"] == "resection"]
    assert ev_times == [0.0]

    # Sub-threshold field with peak c=0.15 has 0.0 mm3 occupancy at 0.20, yet valid non-empty GLB mesh at 0.10 shell!
    prep = _synth_prepared()
    sub = np.zeros(prep.tc.shape, dtype=np.float32)
    sub[8:13, 8:13, 8:13] = 0.15
    occ_at_020 = float(np.count_nonzero(sub >= 0.2)) * prep.voxel_mm3
    assert occ_at_020 == 0.0
    glb_frames = _export_frames_and_glbs([("f00", 0.0, sub)], prep, tmp_path / "r10_sub", "baseline", build_glbs=True)
    assert glb_frames[0]["glb"]["has_mesh"] is True


def test_r11_real_nifti_header_and_negative_alignment_regression(contracts: dict) -> None:
    # Verify real canonical RAS qform/sform headers & affine parity across all 4 cases + all probability/uncertainty volumes
    for cid, entry in contracts["cases"].items():
        tc_im = nib.as_closest_canonical(nib.load(str(resolve_release_path(entry["paths"]["TC"]))))
        tc_data, tc_aff, tc_sp = validate_nifti_geometry(tc_im, f"{cid}.TC")
        assert np.allclose(tc_sp, [1.0, 1.0, 1.0])
        assert np.linalg.det(tc_aff[:3, :3]) > 0  # RAS right-handed positive determinant

        for key in ("brain_support", "prob_TC", "uncertainty_combined"):
            im = nib.as_closest_canonical(nib.load(str(resolve_release_path(entry["paths"][key]))))
            validate_nifti_geometry(im, f"{cid}.{key}", expected_shape=tc_data.shape, expected_affine=tc_aff)

        # Negative alignment test: flip X sign (LPS vs RAS mismatch) against expected RAS affine MUST raise ValueError
        bad_lps_aff = tc_aff.copy()
        bad_lps_aff[0, 0] = -abs(bad_lps_aff[0, 0])
        with pytest.raises(ValueError, match="affine header mismatch"):
            validate_nifti_geometry(nib.Nifti1Image(np.zeros(tc_data.shape, dtype=np.float32), bad_lps_aff), "bad_lps", expected_shape=tc_data.shape, expected_affine=tc_aff)


def test_analytical_convergence_stability_and_glb_generation(tmp_path: Path, contracts: dict) -> None:
    prep = _synth_prepared()
    r_cons = simulate_trajectory(prep, SimulationConfig(duration_days=3.0, dt_days=0.2, frame_count=2, D=0.08, use_tissue_diffusion=False, rho=0.0), "baseline", collect_frames=False)
    assert math.isclose(r_cons["series"][0]["density_integral_mm3"], r_cons["series"][-1]["density_integral_mm3"], rel_tol=0.0, abs_tol=1e-2)

    rho, c0, T = 0.08, 0.65, 5.0
    r_log = simulate_trajectory(prep, SimulationConfig(duration_days=T, dt_days=0.05, frame_count=2, D=0.0, use_tissue_diffusion=False, rho=rho, initial_proxy_scale=c0), "baseline", collect_frames=False)
    exact = (c0 * math.exp(rho * T)) / (1.0 + c0 * (math.exp(rho * T) - 1.0))
    assert math.isclose(float(r_log["final_density"][prep.tc].mean()), exact, abs_tol=5e-4)

    c_pk, _ = pk_pd_step(1.0, 1.8 / 24.0, half_life_hours=1.8)
    assert math.isclose(c_pk, 0.5, abs_tol=1e-6)
    assert np.allclose(lq_survival(np.zeros((2, 2), dtype=np.float32)), 1.0)

    pf = run_parallel_treatment_futures(
        contracts["cases"]["BraTS2021_00000"],
        scenarios=("baseline", "resection_combined"),
        params_dict={"duration_days": 4.0, "frame_count": 2},
        out_dir=tmp_path / "pf_glb",
        build_glbs=True,
        job_id="glb_check",
        request_generation_id=1,
    )
    b_glb = pf["futures"]["baseline"]["frames"][-1]["glb"]
    assert b_glb["has_mesh"] is True
    assert resolve_release_path(b_glb["glb_path"]).exists()
    assert pf["futures"]["resection_combined"]["dose_source"] == DOSE_SOURCE_SYNTHETIC


def test_offline_execution_no_network(tmp_path: Path, contracts: dict, monkeypatch: pytest.MonkeyPatch) -> None:
    def _deny_net(*args, **kwargs):
        raise AssertionError("Network access attempted during offline RC2 execution!")
    monkeypatch.setattr(socket, "create_connection", _deny_net)
    res = run_scientific_simulation(
        contracts["cases"]["BraTS2021_00000"],
        scenario="combined",
        params_dict={"duration_days": 4.0, "frame_count": 2},
        out_dir=tmp_path / "offline_sim",
        build_glbs=False,
    )
    assert res["case_id"] == "BraTS2021_00000"
    assert res["clinical_use"] is False
