import os
import json
import numpy as np
import nibabel as nib
import trimesh
from src.medical_io.nifti_loader import LABEL_SCHEMES, load_canonical_nifti
from src.geometry.mesh_builder import extract_surface_mesh
from src.geometry.spatial_qa import compute_surface_distances_mm, compute_region_geometry_analytics


def build_ai_error_analysis(
    ai_mask_path: str,
    expert_mask_path: str,
    t1_path: str,
    out_dir: str,
    scheme: str,
    entropy_paths: dict = None,
    scale: float = 0.01,
) -> dict:
    """
    تحليل وتجسيد أخطاء الذكاء الاصطناعي (TP, FP, FN) لكل من WT, TC, ET
    مع ربطها بخرائط عدم اليقين (Entropy) وحساب مسافات السطح HD95 و ASSD.
    """
    if expert_mask_path is None or not os.path.exists(expert_mask_path):
        raise ValueError("لا يمكن إنتاج خرائط TP/FP/FN بدون قناع مرجعي حقيقي للخبراء (بند 8).")
    if scheme not in LABEL_SCHEMES:
        raise ValueError(f"يجب تحديد scheme صحيح: {list(LABEL_SCHEMES.keys())}")

    for sub in ["nifti_errors", "meshes"]:
        os.makedirs(os.path.join(out_dir, sub), exist_ok=True)

    ai_info = load_canonical_nifti(ai_mask_path)
    exp_info = load_canonical_nifti(expert_mask_path)
    t1_info = load_canonical_nifti(t1_path)

    if ai_info["shape"] != exp_info["shape"] or not np.allclose(ai_info["affine"], exp_info["affine"], atol=1e-3):
        raise ValueError("قناع الـ AI وقناع الخبراء غير متطابقين في الأبعاد أو الـ affine!")

    ai_arr = ai_info["data"]
    exp_arr = exp_info["data"]
    affine = exp_info["affine"]
    spacing = exp_info["voxel_sizes_mm"]

    # حساب مركز الدماغ ديناميكياً من الحالة الحالية نفسها
    t1_data = t1_info["data"]
    pos = t1_data[t1_data > 0]
    brain_binary = (t1_data > np.percentile(pos, 5)) if (len(pos) > 0 and np.ptp(pos) > 0) else (t1_data > 0)
    center_vox = np.argwhere(brain_binary).mean(axis=0) if np.any(brain_binary) else ((np.array(t1_data.shape) - 1) / 2.0)
    center_mm = nib.affines.apply_affine(affine, center_vox)

    rules = LABEL_SCHEMES[scheme]
    styles = {
        "TP": ([0.15, 0.85, 0.35, 0.45], "True_Positive"),
        "FP": ([0.00, 0.85, 1.00, 0.88], "False_Positive"),
        "FN": ([1.00, 0.72, 0.05, 0.88], "False_Negative"),
    }

    report = {
        "scheme": scheme,
        "brain_center_ras_mm": center_mm.tolist(),
        "scale_mm_to_godot": scale,
        "regions": {},
    }

    for region in ["WT", "TC", "ET"]:
        labels = rules[region]
        ai_bin = np.isin(ai_arr, labels)
        exp_bin = np.isin(exp_arr, labels)

        tp_bin = ai_bin & exp_bin
        fp_bin = ai_bin & (~exp_bin)
        fn_bin = exp_bin & (~ai_bin)

        # حفظ خريطة أخطاء NIfTI موحدة للمنطقة: 1=TP, 2=FP, 3=FN
        err_nifti = np.zeros(ai_arr.shape, dtype=np.uint8)
        err_nifti[tp_bin] = 1
        err_nifti[fp_bin] = 2
        err_nifti[fn_bin] = 3
        err_nii_path = os.path.join(out_dir, "nifti_errors", f"{region}_error_map_ras.nii.gz")
        nib.save(nib.Nifti1Image(err_nifti, affine), err_nii_path)

        # تحميل خريطة عدم اليقين الخاصة بالمنطقة إن وُجدت
        ent_arr = None
        if entropy_paths and region in entropy_paths and os.path.exists(entropy_paths[region]):
            ent_info = load_canonical_nifti(entropy_paths[region])
            if ent_info["shape"] == ai_arr.shape:
                ent_arr = ent_info["data"]

        # بناء مجسمات مستقلة قابلة للتبديل في Godot + مجسم مدمج للمنطقة
        combined_scene = trimesh.Scene()
        cat_stats = {}
        for cat_key, mask_bin in [("TP", tp_bin), ("FP", fp_bin), ("FN", fn_bin)]:
            rgba, label_name = styles[cat_key]
            node_name = f"{region}_{label_name}"
            mesh = extract_surface_mesh(
                mask_bin, affine, center_mm,
                rgba_float=rgba, name=node_name, step_size=1, smooth_sigma=0.3, scale=scale
            )
            glb_rel = None
            if mesh is not None:
                s_single = trimesh.Scene()
                s_single.add_geometry(mesh, node_name=node_name, geom_name=node_name)
                glb_rel = f"meshes/{region}_{cat_key.lower()}.glb"
                s_single.export(os.path.join(out_dir, glb_rel))
                combined_scene.add_geometry(mesh, node_name=node_name, geom_name=node_name)

            geom_stats = compute_region_geometry_analytics(mask_bin, affine, mesh=mesh, scale=scale)
            ent_stats = None
            if ent_arr is not None and np.any(mask_bin):
                vals = ent_arr[mask_bin]
                ent_stats = {
                    "mean_entropy_bits": round(float(vals.mean()), 4),
                    "median_entropy_bits": round(float(np.median(vals)), 4),
                    "frac_high_entropy_ge_0.5": round(float(np.mean(vals >= 0.5)), 4),
                }

            cat_stats[cat_key] = {
                "glb_file": glb_rel,
                "geometry": geom_stats,
                "uncertainty_correlation": ent_stats,
            }

        if len(combined_scene.geometry) > 0:
            combined_scene.export(os.path.join(out_dir, "meshes", f"{region}_errors_combined.glb"))

        # حساب Dice ومسافات السطح ومسافة المراكز
        inter = int(np.sum(tp_bin))
        den = int(np.sum(ai_bin) + np.sum(exp_bin))
        dice_val = round(float(2.0 * inter / den), 4) if den > 0 else 0.0
        surf_dist = compute_surface_distances_mm(ai_bin, exp_bin, spacing)

        c_dist = None
        if np.any(ai_bin) and np.any(exp_bin):
            c_ai = nib.affines.apply_affine(affine, np.argwhere(ai_bin).mean(axis=0))
            c_exp = nib.affines.apply_affine(affine, np.argwhere(exp_bin).mean(axis=0))
            c_dist = round(float(np.linalg.norm(c_ai - c_exp)), 3)

        report["regions"][region] = {
            "dice": dice_val,
            "surface_distances": surf_dist,
            "centroid_distance_mm": c_dist,
            "error_nifti": os.path.relpath(err_nii_path, out_dir),
            "categories": cat_stats,
        }

    with open(os.path.join(out_dir, "ai_error_report.json"), "w", encoding="utf-8") as f:
        json.dump(report, f, indent=2, ensure_ascii=False)
    return report
