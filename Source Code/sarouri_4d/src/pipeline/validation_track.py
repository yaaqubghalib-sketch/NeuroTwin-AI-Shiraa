import os, re, json, glob
import numpy as np
import pandas as pd
import nibabel as nib
import matplotlib.pyplot as plt
from src.geometry.mesh_builder import export_unified_case


def find_brats_case_files(case_dir: str) -> dict:
    """البحث الذكي عن ملفات T1, T1c, T2, FLAIR, SEG داخل مجلد أي حالة."""
    all_nii = sorted(glob.glob(os.path.join(case_dir, "**", "*.nii*"), recursive=True))
    patterns = {
        "T1c":   r"(?:^|[_-])(t1ce|t1c)\.nii",
        "FLAIR": r"(?:^|[_-])(flair|t2f)\.nii",
        "T2":    r"(?:^|[_-])(t2w|t2)\.nii",
        "T1":    r"(?:^|[_-])(t1n|t1)\.nii",
        "SEG":   r"(?:^|[_-])seg\.nii",
    }
    found = {}
    for key, pat in patterns.items():
        for p in all_nii:
            fname = os.path.basename(p).lower()
            if re.search(pat, fname):
                found[key] = p
                break
    return found


def run_validation_track(
    cases_root: str = "data_sample/validation_cases",
    out_root: str = "NeuroTwin_Person2_Unified/track_validation_multicase",
    scheme: str = "brats2021",
):
    os.makedirs(out_root, exist_ok=True)
    case_dirs = sorted([d for d in glob.glob(os.path.join(cases_root, "*")) if os.path.isdir(d)])

    summary_rows = []
    for cdir in case_dirs:
        case_id = os.path.basename(cdir)
        files = find_brats_case_files(cdir)
        required = {"T1", "T1c", "T2", "FLAIR", "SEG"}
        missing = required - set(files.keys())
        if missing:
            print(f"[تخطي {case_id}] ينقصه ملفات NIfTI التالية: {sorted(missing)}")
            summary_rows.append({"case_id": case_id, "status": f"MISSING_FILES: {sorted(missing)}"})
            continue

        out_case_dir = os.path.join(out_root, case_id)
        meta = export_unified_case(
            case_id=case_id,
            modality_paths={k: files[k] for k in ["T1", "T1c", "T2", "FLAIR"]},
            mask_path=files["SEG"],
            out_dir=out_case_dir,
            scheme=scheme,
            dataset_version="BraTS 2021 (Multi-Case Validation Track)",
            data_source=f"Validation Input ({case_id})",
            mask_type="Expert/Reference mask",
        )

        # مطابقة أوتوماتيكية مع metadata.json الخارجي إن وُجد (مثل ملف أسامة)
        ext_meta_path = os.path.join(cdir, "metadata.json")
        cross_check = {}
        match_status = "VALIDATED_NO_EXT_META"
        if os.path.exists(ext_meta_path):
            with open(ext_meta_path, "r", encoding="utf-8") as f:
                ext_meta = json.load(f)
            ext_vols = ext_meta.get("volumes_cm3", {})
            diffs = {}
            for reg in ["WT", "TC", "ET"]:
                if reg in ext_vols:
                    my_v = meta["volumes"][reg]["volume_cm3"]
                    ext_v = float(ext_vols[reg])
                    diffs[reg] = round(abs(my_v - ext_v), 4)
            cross_check = {"external_volumes_cm3": ext_vols, "abs_diff_cm3": diffs}
            match_status = "MATCHED" if all(v < 0.005 for v in diffs.values()) else "VOLUME_MISMATCH"

        # حفظ صورة التطابق البصري داخل مجلد الحالة
        t1c_ras = nib.load(os.path.join(out_case_dir, meta["files"]["nifti_ras_mri"]["T1c"])).get_fdata()
        seg_ras = nib.load(os.path.join(out_case_dir, meta["files"]["nifti_ras_segmentation"])).get_fdata()
        z = int(np.argmax(np.sum(seg_ras > 0, axis=(0, 1))))

        fig, axes = plt.subplots(1, 2, figsize=(10, 4.5))
        img_s = np.rot90(t1c_ras[:, :, z])
        msk_s = np.rot90(seg_ras[:, :, z])
        axes[0].imshow(img_s, cmap="gray")
        axes[0].set_title(f"{case_id} T1c (RAS, z={z})")
        axes[0].axis("off")

        axes[1].imshow(img_s, cmap="gray")
        axes[1].imshow(np.ma.masked_where(msk_s == 0, msk_s), cmap="jet", alpha=0.55)
        axes[1].set_title(f"Overlay | {match_status}")
        axes[1].axis("off")
        plt.tight_layout()
        overlay_png = os.path.join(out_case_dir, "validation_overlay.png")
        plt.savefig(overlay_png, dpi=150)
        plt.show()

        row = {
            "case_id": case_id,
            "status": match_status,
            "orig_orient": "".join(meta["spatial_transforms"]["original_nifti_orientation"]),
            "ras_shape": str(meta["spatial_transforms"]["shape"]),
            "WT_cm3": meta["volumes"]["WT"]["volume_cm3"],
            "TC_cm3": meta["volumes"]["TC"]["volume_cm3"],
            "ET_cm3": meta["volumes"]["ET"]["volume_cm3"],
            "et_mesh_err_mm": meta["spatial_transforms"]["et_mesh_to_mri_com_error_mm"],
            "cross_check_diffs_cm3": json.dumps(cross_check.get("abs_diff_cm3", {})),
        }
        summary_rows.append(row)

    df_sum = pd.DataFrame(summary_rows)
    df_sum.to_csv(os.path.join(out_root, "validation_summary.csv"), index=False)
    with open(os.path.join(out_root, "validation_summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary_rows, f, indent=2, ensure_ascii=False)
    return df_sum
