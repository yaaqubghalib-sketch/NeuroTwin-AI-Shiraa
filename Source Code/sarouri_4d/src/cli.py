import os
import json
import argparse
import numpy as np
from src.geometry.mesh_builder import export_unified_case
from src.geometry.spatial_qa import run_spatial_qa_checks
from src.geometry.error_visualizer import build_ai_error_analysis
from src.engine_4d.twin_4d import DigitalTwin4DEngine
from src.visualization.scalar_field_engine import ScalarFieldVisualizer
from src.visualization.mri_viewer_pipeline import MRIViewerPipeline


def cmd_reconstruct(args):
    modality_paths = {"T1": args.t1, "T1c": args.t1ce, "T2": args.t2, "FLAIR": args.flair}
    meta = export_unified_case(
        case_id=args.case_id,
        modality_paths=modality_paths,
        mask_path=args.ai_mask,
        out_dir=args.out_dir,
        scheme=args.scheme,
        dataset_version=args.dataset_version,
        data_source=args.data_source,
        mask_type=args.mask_type,
        scale=args.scale,
    )

    affine = np.array(meta["spatial_transforms"]["affine_ras_4x4"], dtype=np.float64)
    shape = tuple(meta["spatial_transforms"]["shape"])
    center_mm = np.array(meta["spatial_transforms"]["brain_center_ras_mm"], dtype=np.float64)
    qa = run_spatial_qa_checks(affine, shape, center_mm, scale=args.scale)

    error_summary = None
    if args.expert_mask and os.path.exists(args.expert_mask):
        ent_paths = {}
        if args.wt_entropy: ent_paths["WT"] = args.wt_entropy
        if args.tc_entropy: ent_paths["TC"] = args.tc_entropy
        if args.et_entropy: ent_paths["ET"] = args.et_entropy
        err_rep = build_ai_error_analysis(
            ai_mask_path=args.ai_mask,
            expert_mask_path=args.expert_mask,
            t1_path=args.t1,
            out_dir=os.path.join(args.out_dir, "ai_errors"),
            scheme=args.scheme,
            entropy_paths=ent_paths or None,
            scale=args.scale,
        )
        error_summary = {
            reg: {
                "dice": d["dice"],
                "hd95_mm": d["surface_distances"]["hd95_mm"],
                "assd_mm": d["surface_distances"]["assd_mm"],
                "meshes": {k: f"ai_errors/{v['glb_file']}" for k, v in d["categories"].items() if v["glb_file"]},
            }
            for reg, d in err_rep["regions"].items()
        }

    # عقد التكامل الموحد مع Godot (بند 16)
    contract = {
        "schema_version": "godot_scene_contract_v2.0",
        "model_version": args.model_version,
        "validation_status": "verified_geometry" if qa["all_spatial_qa_passed"] else "spatial_qa_failed",
        "case_metadata": {
            "case_id": args.case_id,
            "dataset_version": args.dataset_version,
            "data_source": args.data_source,
            "label_scheme": args.scheme,
            "mask_type": args.mask_type,
        },
        "mri_sources": meta["files"]["nifti_ras_mri"],
        "mesh_assets": meta["files"]["meshes_glb"],
        "transformations": meta["spatial_transforms"],
        "spatial_qa": qa,
        "measurements": meta["volumes"],
        "error_analysis": error_summary,
        "ui_controls": {
            "layer_visibility": list(meta["layers_3d"].keys()),
            "default_opacity": {"Brain_Shell": 0.16, "Whole_Tumor_WT": 0.35, "Tumor_Core_TC": 0.65, "Enhancing_Tumor_ET": 0.95},
            "supports_threshold_switch": True,
            "supports_time_slider": True,
            "supports_ab_comparison": True,
            "supports_mri_overlays": True,
            "supports_error_visualization": error_summary is not None,
        },
        "warnings": [
            "نموذج بحثي أولي غير مخصص للتشخيص أو اختيار العلاج السريري.",
            "الأحجام محسوبة من فوكسلات القناع الأصلية قبل تنعيم السطح ثلاثي الأبعاد.",
        ],
    }

    contract_path = os.path.join(args.out_dir, "godot_scene_contract.json")
    with open(contract_path, "w", encoding="utf-8") as f:
        json.dump(contract, f, indent=2, ensure_ascii=False)
    print(json.dumps({"status": "ok", "contract_path": contract_path, "spatial_qa_passed": qa["all_spatial_qa_passed"]}, ensure_ascii=False))


def cmd_sim_frame(args):
    center_mm = json.loads(args.center_mm)
    affine_ras = np.array(json.loads(args.affine_json), dtype=np.float64)
    raw_shape = tuple(json.loads(args.raw_shape)) if args.raw_shape else None
    engine = DigitalTwin4DEngine(cache_dir=args.cache_dir, brain_center_ras_mm=center_mm, scale_mm_to_godot=args.scale)
    res = engine.get_or_build_frame_glb(
        scenario_id=args.scenario_id,
        frame_id=args.frame_id,
        file_path=args.file,
        affine_ras=affine_ras,
        raw_shape=raw_shape,
        thresholds=tuple(args.thresholds),
    )
    print(json.dumps(res, indent=2, ensure_ascii=False))


def cmd_scalar_field(args):
    center_mm = json.loads(args.center_mm)
    vis = ScalarFieldVisualizer(center_mm, scale_mm_to_godot=args.scale)
    meta = vis.export_isosurface_field(
        field_nifti_path=args.file,
        field_type=args.field_type,
        units=args.units,
        levels=args.levels,
        out_dir=args.out_dir,
        provenance=args.provenance,
        validation_status=args.validation_status,
        source_model=args.source_model,
    )
    print(json.dumps({"status": "ok", "combined_glb": meta["combined_glb"], "levels": meta["isosurface_levels"]}, ensure_ascii=False))


def cmd_mri_slice(args):
    mods = {"T1": args.t1, "T1c": args.t1ce, "T2": args.t2, "FLAIR": args.flair}
    overlays = {"overlay": args.overlay} if args.overlay else None
    viewer = MRIViewerPipeline(mods, overlays=overlays, scale=args.scale)
    ijk = tuple(args.ijk) if args.ijk else tuple(viewer.godot_to_voxel(args.godot_xyz)["voxel_ijk"])
    meta = viewer.export_triplanar_snapshot(
        modality_name=args.modality,
        ijk=ijk,
        out_png_path=args.out_png,
        out_json_path=args.out_json,
        overlay_name="overlay" if args.overlay else None,
    )
    print(json.dumps({"status": "ok", "linked_crosshair": meta["linked_crosshair"]}, ensure_ascii=False))


def main():
    parser = argparse.ArgumentParser(prog="neurotwin-imaging-cli", description="NeuroTwin Sarouri 4D Medical Visualization CLI")
    sub = parser.add_subparsers(dest="command", required=True)

    p1 = sub.add_parser("reconstruct")
    p1.add_argument("--case-id", required=True)
    p1.add_argument("--t1", required=True)
    p1.add_argument("--t1ce", required=True)
    p1.add_argument("--t2", required=True)
    p1.add_argument("--flair", required=True)
    p1.add_argument("--ai-mask", required=True)
    p1.add_argument("--out-dir", required=True)
    p1.add_argument("--scheme", required=True, choices=["brats2021", "brats2023", "brats2024"])
    p1.add_argument("--dataset-version", default="BraTS2021")
    p1.add_argument("--data-source", default="CLI Input")
    p1.add_argument("--mask-type", default="AI segmentation")
    p1.add_argument("--model-version", default="MONAI_SegResNet_V1.7")
    p1.add_argument("--expert-mask", default=None)
    p1.add_argument("--wt-entropy", default=None)
    p1.add_argument("--tc-entropy", default=None)
    p1.add_argument("--et-entropy", default=None)
    p1.add_argument("--scale", type=float, default=0.01)
    p1.set_defaults(func=cmd_reconstruct)

    p2 = sub.add_parser("sim-frame")
    p2.add_argument("--scenario-id", required=True)
    p2.add_argument("--frame-id", required=True)
    p2.add_argument("--file", required=True)
    p2.add_argument("--center-mm", required=True)
    p2.add_argument("--affine-json", required=True)
    p2.add_argument("--raw-shape", default=None)
    p2.add_argument("--cache-dir", default="cache_4d")
    p2.add_argument("--thresholds", nargs=2, type=float, default=[0.5, 0.1])
    p2.add_argument("--scale", type=float, default=0.01)
    p2.set_defaults(func=cmd_sim_frame)

    p3 = sub.add_parser("scalar-field")
    p3.add_argument("--file", required=True)
    p3.add_argument("--field-type", required=True)
    p3.add_argument("--units", required=True)
    p3.add_argument("--levels", nargs="+", type=float, required=True)
    p3.add_argument("--out-dir", required=True)
    p3.add_argument("--center-mm", required=True)
    p3.add_argument("--provenance", required=True)
    p3.add_argument("--validation-status", required=True)
    p3.add_argument("--source-model", default="V1.8_Engine")
    p3.add_argument("--scale", type=float, default=0.01)
    p3.set_defaults(func=cmd_scalar_field)

    p4 = sub.add_parser("mri-slice")
    p4.add_argument("--t1", required=True)
    p4.add_argument("--t1ce", required=True)
    p4.add_argument("--t2", required=True)
    p4.add_argument("--flair", required=True)
    p4.add_argument("--modality", default="T1c")
    p4.add_argument("--ijk", nargs=3, type=int, default=None)
    p4.add_argument("--godot-xyz", nargs=3, type=float, default=[0.0, 0.0, 0.0])
    p4.add_argument("--overlay", default=None)
    p4.add_argument("--out-png", required=True)
    p4.add_argument("--out-json", required=True)
    p4.add_argument("--scale", type=float, default=0.01)
    p4.set_defaults(func=cmd_mri_slice)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
