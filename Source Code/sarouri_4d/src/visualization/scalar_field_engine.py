import os
import json
import numpy as np
import nibabel as nib
import trimesh
from src.medical_io.nifti_loader import load_canonical_nifti
from src.geometry.mesh_builder import extract_surface_mesh


class ScalarFieldVisualizer:
    """
    محرك تصور عام لأي حقل حجمي (Scalar Field) من V1.7 / V1.8:
    - يدعم: Tumor Density، Radiation Dose (Gy)، Surviving Fraction،
      Resection Geometry، Spatial Drug Concentration (إن وُجد)، TTFields (إن وُجد).
    - يحفظ دائماً المصدر (provenance) ونوع التحقق (validation_status) والوحدات.
    """

    def __init__(self, brain_center_ras_mm: list, scale_mm_to_godot: float = 0.01):
        self.brain_center_ras_mm = np.array(brain_center_ras_mm, dtype=np.float64)
        self.scale = float(scale_mm_to_godot)

    def export_isosurface_field(
        self,
        field_nifti_path: str,
        field_type: str,
        units: str,
        levels: list,
        out_dir: str,
        provenance: str,
        validation_status: str,
        source_model: str = "unknown",
        valid_domain_mask_path: str = None,
        color_palette: list = None,
        ref_affine_ras: np.ndarray = None,
        ref_shape: tuple = None,
    ) -> dict:
        if field_type == "radiation_dose" and units.lower() != "gy":
            raise ValueError(f"حقل الجرعة الإشعاعية يتطلب وحدة Gy فقط! وصلنا: {units}")

        os.makedirs(out_dir, exist_ok=True)
        info = load_canonical_nifti(field_nifti_path)
        arr, affine = info["data"].astype(np.float32), info["affine"]

        if ref_shape is not None and info["shape"] != tuple(ref_shape):
            raise ValueError(f"تعارض أبعاد الحقل {field_type}: {info['shape']} != {ref_shape}")
        if ref_affine_ras is not None and not np.allclose(affine, ref_affine_ras, atol=1e-3):
            raise ValueError(f"تعارض affine في الحقل {field_type}!")

        if valid_domain_mask_path and os.path.exists(valid_domain_mask_path):
            dom = load_canonical_nifti(valid_domain_mask_path)
            if dom["shape"] != info["shape"]:
                raise ValueError("أبعاد valid_domain_mask لا تطابق الحقل!")
            arr = np.where(dom["data"] > 0, arr, 0.0)

        voxel_mm3 = float(np.abs(np.linalg.det(affine[:3, :3])))
        default_colors = [
            [1.00, 0.25, 0.15, 0.78],
            [1.00, 0.70, 0.10, 0.45],
            [0.15, 0.75, 1.00, 0.25],
            [0.45, 0.90, 0.45, 0.18],
        ]
        palette = color_palette or default_colors

        scene = trimesh.Scene()
        level_summaries = []

        for idx, lvl in enumerate(sorted(levels, reverse=True)):
            mask = arr >= float(lvl)
            vol_mm3 = round(float(np.sum(mask)) * voxel_mm3, 3)
            rgba = palette[idx % len(palette)]
            layer_name = f"{field_type}_ge_{lvl}_{units}"

            mesh = extract_surface_mesh(
                mask, affine, self.brain_center_ras_mm,
                rgba_float=rgba, name=layer_name, step_size=1, smooth_sigma=0.4, scale=self.scale
            )
            glb_single = None
            if mesh is not None:
                s = trimesh.Scene()
                s.add_geometry(mesh, node_name=layer_name, geom_name=layer_name)
                glb_single = f"{field_type}_level_{lvl}.glb"
                s.export(os.path.join(out_dir, glb_single))
                scene.add_geometry(mesh, node_name=layer_name, geom_name=layer_name)

            level_summaries.append({
                "level": float(lvl),
                "units": units,
                "occupancy_mm3": vol_mm3,
                "occupancy_cm3": round(vol_mm3 / 1000.0, 4),
                "has_mesh": mesh is not None,
                "glb_file": glb_single,
            })

        combined_glb = None
        if len(scene.geometry) > 0:
            combined_glb = f"{field_type}_isosurfaces_combined.glb"
            scene.export(os.path.join(out_dir, combined_glb))

        metadata = {
            "field_type": field_type,
            "units": units,
            "shape": list(info["shape"]),
            "spacing_mm": list(info["voxel_sizes_mm"]),
            "affine_ras_4x4": affine.tolist(),
            "source_model": source_model,
            "provenance": provenance,
            "validation_status": validation_status,
            "stats": {
                "min": round(float(arr.min()), 4),
                "max": round(float(arr.max()), 4),
                "mean_nonzero": round(float(arr[arr > 0].mean()), 4) if np.any(arr > 0) else 0.0,
            },
            "combined_glb": combined_glb,
            "isosurface_levels": level_summaries,
        }
        with open(os.path.join(out_dir, f"{field_type}_field_metadata.json"), "w", encoding="utf-8") as f:
            json.dump(metadata, f, indent=2, ensure_ascii=False)
        return metadata

    def export_virtual_resection_visualization(
        self,
        pre_resection_path: str,
        post_resection_path: str,
        out_dir: str,
        threshold: float = 0.5,
        raw_shape: tuple = None,
        raw_affine_ras: np.ndarray = None,
    ) -> dict:
        """تجسيد الاستئصال الافتراضي: المنطقة المستأصلة مقابل الكتلة المتبقية (بند 9.4)."""
        os.makedirs(out_dir, exist_ok=True)

        def _load(p):
            if p.endswith(".raw"):
                return np.fromfile(p, dtype="<f4").reshape(tuple(raw_shape)), np.array(raw_affine_ras, dtype=np.float64)
            i = load_canonical_nifti(p)
            return i["data"].astype(np.float32), i["affine"]

        pre_arr, aff = _load(pre_resection_path)
        post_arr, _ = _load(post_resection_path)
        voxel_mm3 = float(np.abs(np.linalg.det(aff[:3, :3])))

        pre_bin = pre_arr >= threshold
        post_bin = post_arr >= threshold
        removed_bin = pre_bin & (~post_bin)

        scene = trimesh.Scene()
        outputs = {}
        for key, mask_b, rgba, name in [
            ("removed", removed_bin, [0.78, 0.15, 0.85, 0.65], "Resection_Removed_Region"),
            ("residual", post_bin, [1.00, 0.35, 0.10, 0.92], "Resection_Residual_Region"),
        ]:
            m = extract_surface_mesh(
                mask_b, aff, self.brain_center_ras_mm,
                rgba_float=rgba, name=name, step_size=1, smooth_sigma=0.4, scale=self.scale
            )
            if m is not None:
                s = trimesh.Scene()
                s.add_geometry(m, node_name=name, geom_name=name)
                fn = f"resection_{key}.glb"
                s.export(os.path.join(out_dir, fn))
                scene.add_geometry(m, node_name=name, geom_name=name)
                outputs[key] = fn
            else:
                outputs[key] = None

        if len(scene.geometry) > 0:
            scene.export(os.path.join(out_dir, "resection_before_after_combined.glb"))

        pre_mm3 = round(float(np.sum(pre_bin)) * voxel_mm3, 2)
        rem_mm3 = round(float(np.sum(removed_bin)) * voxel_mm3, 2)
        res_mm3 = round(float(np.sum(post_bin)) * voxel_mm3, 2)

        rep = {
            "threshold": threshold,
            "pre_resection_occupancy_mm3": pre_mm3,
            "removed_occupancy_mm3": rem_mm3,
            "residual_occupancy_mm3": res_mm3,
            "resection_extent_percent": round((rem_mm3 / pre_mm3) * 100.0, 2) if pre_mm3 > 0 else 0.0,
            "glb_files": outputs,
            "disclaimer": "تجربة استئصال هندسية افتراضية ضمن نموذج بحثي؛ ليست محاكاة جراحية سريرية معتمدة.",
        }
        with open(os.path.join(out_dir, "resection_report.json"), "w", encoding="utf-8") as f:
            json.dump(rep, f, indent=2, ensure_ascii=False)
        return rep
