import nibabel as nib
import numpy as np


LABEL_SCHEMES = {
    "brats2021": {"WT": [1, 2, 4], "TC": [1, 4], "ET": [4], "RC": []},
    "brats2023": {"WT": [1, 2, 3], "TC": [1, 3], "ET": [3], "RC": []},
    "brats2024": {"WT": [1, 2, 3], "TC": [1, 3], "ET": [3], "RC": [4]},
}


def load_canonical_nifti(file_path: str, save_canonical_path: str = None):
    img = nib.load(file_path)
    img_canonical = nib.as_closest_canonical(img)
    if save_canonical_path is not None:
        nib.save(img_canonical, save_canonical_path)

    data = img_canonical.get_fdata()
    affine = img_canonical.affine
    voxel_sizes = nib.affines.voxel_sizes(affine)
    voxel_vol_mm3 = float(np.abs(np.linalg.det(affine[:3, :3])))
    return {
        "data": data,
        "affine": affine,
        "shape": data.shape,
        "voxel_sizes_mm": tuple(float(v) for v in voxel_sizes),
        "voxel_volume_mm3": voxel_vol_mm3,
        "orientation": nib.aff2axcodes(affine),
    }


def verify_case_modalities(modality_paths: dict) -> dict:
    loaded = {name: load_canonical_nifti(path) for name, path in modality_paths.items()}
    ref_name = next(iter(loaded))
    ref = loaded[ref_name]
    for name, info in loaded.items():
        if info["shape"] != ref["shape"]:
            raise ValueError(f"اختلاف أبعاد: {name} {info['shape']} != {ref_name} {ref['shape']}")
        if not np.allclose(info["affine"], ref["affine"], atol=1e-3):
            raise ValueError(f"اختلاف affine بين {name} و {ref_name} — الصور غير متحاذية!")
    return loaded


def compute_brats_volumes(mask_data: np.ndarray, affine: np.ndarray, scheme: str) -> dict:
    """حساب الأحجام بدقة وفق إصدار BraTS المحدد صراحةً (بدون افتراضي صامت)."""
    if scheme not in LABEL_SCHEMES:
        raise ValueError(f"مخطط غير معروف: {scheme}. يجب تحديد واحد من: {list(LABEL_SCHEMES.keys())}")

    rules = LABEL_SCHEMES[scheme]
    voxel_vol_mm3 = float(np.abs(np.linalg.det(affine[:3, :3])))
    unique_labels = np.unique(mask_data).astype(int).tolist()

    def _stats(label_list):
        if not label_list:
            return {"voxel_count": 0, "volume_mm3": 0.0, "volume_cm3": 0.0, "center_of_mass_mm": None, "bbox_min_mm": None, "bbox_max_mm": None}
        binary_mask = np.isin(mask_data, label_list)
        count = int(np.sum(binary_mask))
        vol_mm3 = count * voxel_vol_mm3
        vol_cm3 = vol_mm3 / 1000.0
        com_mm, bbox_min_mm, bbox_max_mm = None, None, None

        if count > 0:
            coords = np.argwhere(binary_mask)
            com_mm = nib.affines.apply_affine(affine, coords.mean(axis=0)).tolist()
            corners_mm = nib.affines.apply_affine(affine, np.array([coords.min(axis=0), coords.max(axis=0)]))
            bbox_min_mm = corners_mm.min(axis=0).tolist()
            bbox_max_mm = corners_mm.max(axis=0).tolist()

        return {
            "voxel_count": count,
            "volume_mm3": round(vol_mm3, 3),
            "volume_cm3": round(vol_cm3, 4),
            "center_of_mass_mm": com_mm,
            "bbox_min_mm": bbox_min_mm,
            "bbox_max_mm": bbox_max_mm,
        }

    out = {
        "label_scheme": scheme,
        "unique_labels_found": unique_labels,
        "voxel_volume_mm3": round(voxel_vol_mm3, 4),
    }
    for region, labels in rules.items():
        out[region] = _stats(labels)
    return out
