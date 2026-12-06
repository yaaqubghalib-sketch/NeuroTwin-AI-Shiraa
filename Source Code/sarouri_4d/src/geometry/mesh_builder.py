import os
import json
import numpy as np
import nibabel as nib
import trimesh
from scipy.ndimage import gaussian_filter
from skimage.measure import marching_cubes
from src.medical_io.nifti_loader import (
    LABEL_SCHEMES,
    load_canonical_nifti,
    compute_brats_volumes,
)


def ras_mm_to_godot(verts_mm: np.ndarray, center_mm: np.ndarray, scale: float = 0.01) -> np.ndarray:
    centered = (verts_mm - center_mm) * scale
    return np.column_stack([centered[:, 0], centered[:, 2], -centered[:, 1]])


def godot_to_ras_mm(verts_godot: np.ndarray, center_mm: np.ndarray, scale: float = 0.01) -> np.ndarray:
    ras_scaled = np.column_stack([verts_godot[:, 0], -verts_godot[:, 2], verts_godot[:, 1]])
    return (ras_scaled / scale) + center_mm


def extract_surface_mesh(
    binary_mask: np.ndarray,
    affine: np.ndarray,
    center_mm: np.ndarray,
    rgba_float: list,
    name: str,
    step_size: int = 1,
    smooth_sigma: float = 0.0,
    scale: float = 0.01,
):
    if np.sum(binary_mask) < 10:
        return None

    vol = binary_mask.astype(np.float32)
    if smooth_sigma > 0:
        vol = gaussian_filter(vol, sigma=smooth_sigma)

    verts_vox, faces, _, _ = marching_cubes(vol, level=0.5, step_size=step_size)
    verts_mm = nib.affines.apply_affine(affine, verts_vox)
    verts_godot = ras_mm_to_godot(verts_mm, center_mm=center_mm, scale=scale)

    mesh = trimesh.Trimesh(vertices=verts_godot, faces=faces, process=True)
    alpha_mode = "BLEND" if rgba_float[3] < 1.0 else "OPAQUE"
    mat = trimesh.visual.material.PBRMaterial(
        name=name,
        baseColorFactor=rgba_float,
        alphaMode=alpha_mode,
        roughnessFactor=0.45,
        metallicFactor=0.05,
        doubleSided=True,
    )
    mesh.visual = trimesh.visual.TextureVisuals(material=mat)
    return mesh


def build_twin_glb(
    t1_data: np.ndarray,
    mask_data: np.ndarray,
    affine: np.ndarray,
    volumes_report: dict,
    out_glb_path: str,
    out_meta_path: str,
    scheme: str,
    mask_source: str = "Expert/Reference mask",
    scale: float = 0.01,
):
    if scheme not in LABEL_SCHEMES:
        raise ValueError(f"يجب تحديد scheme صحيح: {list(LABEL_SCHEMES.keys())}")

    pos = t1_data[t1_data > 0]
    brain_binary = (t1_data > np.percentile(pos, 5)) if (len(pos) > 0 and np.ptp(pos) > 0) else (t1_data > 0)
    center_vox = np.argwhere(brain_binary).mean(axis=0) if np.any(brain_binary) else ((np.array(t1_data.shape) - 1) / 2.0)
    center_mm = nib.affines.apply_affine(affine, center_vox)

    scene = trimesh.Scene()
    layers_info = {}

    brain_mesh = extract_surface_mesh(
        brain_binary, affine, center_mm,
        rgba_float=[0.70, 0.80, 0.92, 0.16],
        name="Brain_Shell", step_size=2, smooth_sigma=1.2, scale=scale,
    )
    if brain_mesh is not None:
        scene.add_geometry(brain_mesh, node_name="Brain_Shell", geom_name="Brain_Shell")
        layers_info["Brain_Shell"] = {"vertices": int(len(brain_mesh.vertices)), "faces": int(len(brain_mesh.faces))}

    rules = LABEL_SCHEMES[scheme]
    layer_styles = {
        "WT": {"rgba": [0.15, 0.85, 0.55, 0.30], "label": "Whole_Tumor_WT"},
        "TC": {"rgba": [1.00, 0.65, 0.10, 0.55], "label": "Tumor_Core_TC"},
        "ET": {"rgba": [1.00, 0.25, 0.15, 0.95], "label": "Enhancing_Tumor_ET"},
        "RC": {"rgba": [0.65, 0.20, 0.85, 0.90], "label": "Resection_Cavity_RC"},
    }

    for region_key, style in layer_styles.items():
        labels = rules.get(region_key, [])
        if not labels:
            continue
        region_mask = np.isin(mask_data, labels)
        mesh = extract_surface_mesh(
            region_mask, affine, center_mm,
            rgba_float=style["rgba"], name=style["label"],
            step_size=1, smooth_sigma=0.4, scale=scale,
        )
        if mesh is not None:
            scene.add_geometry(mesh, node_name=style["label"], geom_name=style["label"])
            layers_info[style["label"]] = {
                "vertices": int(len(mesh.vertices)),
                "faces": int(len(mesh.faces)),
                "volume_cm3_pre_smoothing": volumes_report[region_key]["volume_cm3"],
            }

    scene.export(out_glb_path)
    metadata = {
        "mask_source": mask_source,
        "label_scheme": scheme,
        "coordinate_system": "Godot_Y_up (converted from RAS mm)",
        "scale_mm_to_godot": scale,
        "brain_center_ras_mm": center_mm.tolist(),
        "volumes": volumes_report,
        "layers_3d": layers_info,
    }
    with open(out_meta_path, "w", encoding="utf-8") as f:
        json.dump(metadata, f, indent=2, ensure_ascii=False)
    return metadata


def export_unified_case(
    case_id: str,
    modality_paths: dict,
    mask_path: str,
    out_dir: str,
    scheme: str,
    dataset_version: str,
    data_source: str,
    mask_type: str = "Expert/Reference mask",
    scale: float = 0.01,
) -> dict:
    """
    الدالة الموحدة للفريق:
    1) توحّد وتحفظ ملفات NIfTI في فضاء Canonical RAS (لأسامة ويعقوب).
    2) تتحقق من تطابق الأبعاد والـ affine بين MRI والقناع.
    3) تحسب الأحجام قبل التنعيم وتستخرج مجسمات منفصلة ومدمجة (ليونس).
    4) تصدر metadata.json موحد بكل التحويلات المكانية وفحص خطأ تطابق المجسم.
    """
    if scheme not in LABEL_SCHEMES:
        raise ValueError(f"يجب تحديد scheme صحيح: {list(LABEL_SCHEMES.keys())}")

    for sub in ["nifti_ras/mri", "nifti_ras/segmentation", "meshes", "metrics"]:
        os.makedirs(os.path.join(out_dir, sub), exist_ok=True)

    # 1. فحص الاتجاه الأصلي قبل التوحيد + حفظ Canonical RAS NIfTI
    raw_t1c = nib.load(modality_paths["T1c"])
    orig_orientation = nib.aff2axcodes(raw_t1c.affine)

    loaded_mods = {}
    ras_mri_paths = {}
    for mod_name, src_path in modality_paths.items():
        out_nii = os.path.join(out_dir, "nifti_ras/mri", f"{case_id}_{mod_name.lower()}_ras.nii.gz")
        loaded_mods[mod_name] = load_canonical_nifti(src_path, save_canonical_path=out_nii)
        ras_mri_paths[mod_name] = out_nii

    out_seg_nii = os.path.join(out_dir, "nifti_ras/segmentation", f"{case_id}_seg_ras.nii.gz")
    seg_info = load_canonical_nifti(mask_path, save_canonical_path=out_seg_nii)

    # 2. التحقق الصارم من تطابق الـ shape والـ affine بين كل الوسائط والقناع
    ref = loaded_mods["T1c"]
    for name, info in list(loaded_mods.items()) + [("SEG", seg_info)]:
        if info["shape"] != ref["shape"]:
            raise ValueError(f"تعارض أبعاد في {name}: {info['shape']} != {ref['shape']}")
        if not np.allclose(info["affine"], ref["affine"], atol=1e-3):
            raise ValueError(f"تعارض affine في {name}!")

    # 3. حساب الأحجام بدقة من القناع قبل التنعيم
    volumes = compute_brats_volumes(seg_info["data"], seg_info["affine"], scheme=scheme)

    # 4. بناء المجسمات (منفصلة + مدمجة) بنفس نقطة الأصل تماماً
    t1_data = loaded_mods["T1"]["data"]
    mask_data = seg_info["data"]
    affine = seg_info["affine"]

    pos = t1_data[t1_data > 0]
    brain_binary = (t1_data > np.percentile(pos, 5)) if (len(pos) > 0 and np.ptp(pos) > 0) else (t1_data > 0)
    center_vox = np.argwhere(brain_binary).mean(axis=0) if np.any(brain_binary) else ((np.array(t1_data.shape) - 1) / 2.0)
    center_mm = nib.affines.apply_affine(affine, center_vox)

    combined_scene = trimesh.Scene()
    layers_info = {}
    exported_meshes = {}

    def _save_layer(mesh_obj, short_key, node_name, vol_cm3=None):
        if mesh_obj is None:
            return
        single_scene = trimesh.Scene()
        single_scene.add_geometry(mesh_obj, node_name=node_name, geom_name=node_name)
        glb_path = os.path.join(out_dir, "meshes", f"{short_key}.glb")
        single_scene.export(glb_path)

        combined_scene.add_geometry(mesh_obj, node_name=node_name, geom_name=node_name)
        exported_meshes[short_key] = f"meshes/{short_key}.glb"
        info_dict = {"vertices": int(len(mesh_obj.vertices)), "faces": int(len(mesh_obj.faces))}
        if vol_cm3 is not None:
            info_dict["volume_cm3_pre_smoothing"] = vol_cm3
        layers_info[node_name] = info_dict

    brain_mesh = extract_surface_mesh(
        brain_binary, affine, center_mm,
        rgba_float=[0.70, 0.80, 0.92, 0.16], name="Brain_Shell",
        step_size=2, smooth_sigma=1.2, scale=scale,
    )
    _save_layer(brain_mesh, "brain_shell", "Brain_Shell")

    rules = LABEL_SCHEMES[scheme]
    styles = {
        "wt": ([0.15, 0.85, 0.55, 0.35], "Whole_Tumor_WT"),
        "tc": ([1.00, 0.65, 0.10, 0.65], "Tumor_Core_TC"),
        "et": ([1.00, 0.25, 0.15, 0.95], "Enhancing_Tumor_ET"),
        "rc": ([0.65, 0.20, 0.85, 0.90], "Resection_Cavity_RC"),
    }

    et_alignment_error_mm = None
    for short_key, (rgba, node_name) in styles.items():
        region_key = short_key.upper()
        labels = rules.get(region_key, [])
        if not labels:
            continue
        m_obj = extract_surface_mesh(
            np.isin(mask_data, labels), affine, center_mm,
            rgba_float=rgba, name=node_name, step_size=1, smooth_sigma=0.4, scale=scale,
        )
        _save_layer(m_obj, short_key, node_name, vol_cm3=volumes[region_key]["volume_cm3"])

        # قياس دقة تطابق مجسم ET مع الصورة الأصلية بالمليمتر
        if short_key == "et" and m_obj is not None and volumes["ET"]["center_of_mass_mm"] is not None:
            recovered_mm = godot_to_ras_mm(m_obj.vertices, center_mm, scale=scale)
            et_alignment_error_mm = round(
                float(np.linalg.norm(recovered_mm.mean(axis=0) - np.array(volumes["ET"]["center_of_mass_mm"]))),
                4,
            )

    combined_glb_path = os.path.join(out_dir, "meshes", "twin_combined.glb")
    combined_scene.export(combined_glb_path)
    exported_meshes["twin_combined"] = "meshes/twin_combined.glb"

    # 5. حفظ measurements.json و metadata.json الموحد
    metadata = {
        "case_id": case_id,
        "dataset_version": dataset_version,
        "data_source": data_source,
        "label_scheme": scheme,
        "label_definitions": rules,
        "mask_type": mask_type,
        "spatial_transforms": {
            "original_nifti_orientation": list(orig_orientation),
            "canonical_nifti_orientation": list(seg_info["orientation"]),
            "shape": list(seg_info["shape"]),
            "voxel_sizes_mm": list(seg_info["voxel_sizes_mm"]),
            "affine_ras_4x4": affine.tolist(),
            "godot_coordinate_system": "Godot_Y_up",
            "ras_mm_to_godot_rule": "(x_ras, z_ras, -y_ras) * scale",
            "scale_mm_to_godot": scale,
            "brain_center_ras_mm": center_mm.tolist(),
            "et_mesh_to_mri_com_error_mm": et_alignment_error_mm,
        },
        "files": {
            "nifti_ras_mri": {k: os.path.relpath(v, out_dir) for k, v in ras_mri_paths.items()},
            "nifti_ras_segmentation": os.path.relpath(out_seg_nii, out_dir),
            "meshes_glb": exported_meshes,
        },
        "volumes": volumes,
        "layers_3d": layers_info,
    }

    with open(os.path.join(out_dir, "metrics", "measurements.json"), "w", encoding="utf-8") as f:
        json.dump({"case_id": case_id, "label_scheme": scheme, "mask_type": mask_type, "volumes": volumes}, f, indent=2, ensure_ascii=False)

    with open(os.path.join(out_dir, "metadata.json"), "w", encoding="utf-8") as f:
        json.dump(metadata, f, indent=2, ensure_ascii=False)

    return metadata
