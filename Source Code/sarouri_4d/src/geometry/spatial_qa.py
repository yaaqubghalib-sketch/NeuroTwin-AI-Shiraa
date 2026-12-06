import numpy as np
import nibabel as nib
from scipy.ndimage import label as cc_label, binary_erosion, generate_binary_structure, distance_transform_edt
from src.geometry.mesh_builder import ras_mm_to_godot, godot_to_ras_mm


def compute_surface_distances_mm(mask_a: np.ndarray, mask_b: np.ndarray, spacing_mm: tuple) -> dict:
    """حساب HD95 و ASSD بالمليمتر بأسطح 6-connected مطابقاً لتعريف V1.7 (صفحة 12)."""
    a = np.asarray(mask_a, dtype=bool)
    b = np.asarray(mask_b, dtype=bool)
    if not np.any(a) or not np.any(b):
        return {"hd95_mm": None, "assd_mm": None, "note": "Empty mask; surface distance undefined."}

    struct = generate_binary_structure(3, 1)  # 6-connected
    surf_a = a ^ binary_erosion(a, structure=struct, border_value=0)
    surf_b = b ^ binary_erosion(b, structure=struct, border_value=0)

    dt_to_b = distance_transform_edt(~surf_b, sampling=spacing_mm)
    dt_to_a = distance_transform_edt(~surf_a, sampling=spacing_mm)

    d_ab = dt_to_b[surf_a]
    d_ba = dt_to_a[surf_b]

    hd95 = float(max(np.percentile(d_ab, 95), np.percentile(d_ba, 95)))
    assd = float(0.5 * (d_ab.mean() + d_ba.mean()))
    return {"hd95_mm": round(hd95, 3), "assd_mm": round(assd, 3)}


def compute_region_geometry_analytics(binary_mask: np.ndarray, affine_ras: np.ndarray, mesh=None, scale: float = 0.01) -> dict:
    """فصل القياسات المستخرجة من الفوكسلات عن القياسات المستخرجة من المجسم (بند 13)."""
    mask = np.asarray(binary_mask, dtype=bool)
    voxel_mm3 = float(np.abs(np.linalg.det(affine_ras[:3, :3])))
    count = int(np.sum(mask))

    voxel_metrics = {
        "voxel_count": count,
        "physical_volume_mm3": round(count * voxel_mm3, 3),
        "physical_volume_cm3": round((count * voxel_mm3) / 1000.0, 4),
        "connected_components": 0,
        "centroid_ras_mm": None,
        "bbox_min_ras_mm": None,
        "bbox_max_ras_mm": None,
        "max_spatial_extent_mm": 0.0,
    }

    if count > 0:
        _, n_comp = cc_label(mask)
        coords = np.argwhere(mask)
        centroid_mm = nib.affines.apply_affine(affine_ras, coords.mean(axis=0))
        corners_mm = nib.affines.apply_affine(affine_ras, np.array([coords.min(axis=0), coords.max(axis=0)]))
        bmin, bmax = corners_mm.min(axis=0), corners_mm.max(axis=0)
        extent = float(np.linalg.norm(bmax - bmin))

        voxel_metrics.update({
            "connected_components": int(n_comp),
            "centroid_ras_mm": [round(float(x), 3) for x in centroid_mm],
            "bbox_min_ras_mm": [round(float(x), 3) for x in bmin],
            "bbox_max_ras_mm": [round(float(x), 3) for x in bmax],
            "max_spatial_extent_mm": round(extent, 3),
        })

    mesh_metrics = None
    if mesh is not None and len(mesh.vertices) > 0:
        area_mm2 = float(mesh.area) / (scale ** 2)
        mesh_metrics = {
            "vertices": int(len(mesh.vertices)),
            "faces": int(len(mesh.faces)),
            "surface_area_mm2": round(area_mm2, 2),
            "is_watertight": bool(mesh.is_watertight),
        }

    return {"voxel_derived": voxel_metrics, "mesh_derived": mesh_metrics}


def run_spatial_qa_checks(affine_ras: np.ndarray, shape: tuple, brain_center_ras_mm: np.ndarray, scale: float = 0.01) -> dict:
    """فحص الاتجاهات (L/R, A/P, S/I) ونقاط الاختبار معلومة الإحداثيات بين RAS و Godot."""
    orient = nib.aff2axcodes(affine_ras)
    spacing = [round(float(x), 4) for x in nib.affines.voxel_sizes(affine_ras)]

    # اختبار 6 معالم اتجاهية حول مركز الدماغ: R/L, A/P, S/I
    offset_mm = 20.0
    landmarks_ras = {
        "Right (+X)":     brain_center_ras_mm + np.array([+offset_mm, 0, 0]),
        "Left (-X)":      brain_center_ras_mm + np.array([-offset_mm, 0, 0]),
        "Anterior (+Y)":  brain_center_ras_mm + np.array([0, +offset_mm, 0]),
        "Posterior (-Y)": brain_center_ras_mm + np.array([0, -offset_mm, 0]),
        "Superior (+Z)":  brain_center_ras_mm + np.array([0, 0, +offset_mm]),
        "Inferior (-Z)":  brain_center_ras_mm + np.array([0, 0, -offset_mm]),
    }

    pts_ras = np.array(list(landmarks_ras.values()))
    pts_godot = ras_mm_to_godot(pts_ras, brain_center_ras_mm, scale=scale)
    pts_recovered = godot_to_ras_mm(pts_godot, brain_center_ras_mm, scale=scale)
    roundtrip_err = float(np.max(np.abs(pts_recovered - pts_ras)))

    # التحقق من اتجاه المحاور في Godot Y-up: Right=+X, Superior=+Y, Anterior=-Z
    gd_map = dict(zip(landmarks_ras.keys(), pts_godot))
    lr_ok = bool(gd_map["Right (+X)"][0] > 0 and gd_map["Left (-X)"][0] < 0)
    si_ok = bool(gd_map["Superior (+Z)"][1] > 0 and gd_map["Inferior (-Z)"][1] < 0)
    ap_ok = bool(gd_map["Anterior (+Y)"][2] < 0 and gd_map["Posterior (-Y)"][2] > 0)

    return {
        "canonical_orientation": "".join(orient),
        "is_canonical_ras": orient == ("R", "A", "S"),
        "shape": list(shape),
        "voxel_spacing_mm": spacing,
        "ras_to_godot_roundtrip_max_error_mm": round(roundtrip_err, 8),
        "orientation_axis_checks_godot": {
            "left_right_valid": lr_ok,
            "superior_inferior_valid": si_ok,
            "anterior_posterior_valid": ap_ok,
        },
        "all_spatial_qa_passed": bool(orient == ("R", "A", "S") and roundtrip_err < 1e-6 and lr_ok and si_ok and ap_ok),
    }
