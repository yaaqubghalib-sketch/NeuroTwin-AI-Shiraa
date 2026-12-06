import os
import json
import time
import hashlib
import tracemalloc
import numpy as np
import nibabel as nib
import trimesh
from scipy.ndimage import label as cc_label
from src.geometry.mesh_builder import extract_surface_mesh, ras_mm_to_godot


def compute_file_sha256(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


class DigitalTwin4DEngine:
    """
    محرك إعادة البناء والتوأم رباعي الأبعاد (4D Digital Twin Engine):
    - يدعم حقول .raw (ROI مقصوص) وحقول .nii/.nii.gz الكاملة تلقائياً.
    - يولّد مجسمات .glb عند الطلب مع تخزين مؤقت (On-Demand + Cache) ببصمة SHA-256.
    - لا ينتج مجسمات وهمية عند فراغ الطبقة، ويمنع التداخل البصري عبر أحداث الاستئصال اللحظية.
    """

    def __init__(self, cache_dir: str, brain_center_ras_mm: list, scale_mm_to_godot: float = 0.01):
        self.cache_dir = cache_dir
        self.brain_center_ras_mm = np.array(brain_center_ras_mm, dtype=np.float64)
        self.scale = float(scale_mm_to_godot)
        os.makedirs(self.cache_dir, exist_ok=True)

    @staticmethod
    def load_scalar_volume(file_path: str, affine_ras: np.ndarray = None, raw_shape: tuple = None, dtype: str = "<f4") -> tuple:
        if file_path.endswith(".raw"):
            if raw_shape is None or affine_ras is None:
                raise ValueError("ملفات .raw تتطلب تمرير raw_shape و affine_ras.")
            arr = np.fromfile(file_path, dtype=dtype).reshape(tuple(raw_shape))
            return arr.astype(np.float32), np.array(affine_ras, dtype=np.float64)
        else:
            img = nib.as_closest_canonical(nib.load(file_path))
            return img.get_fdata().astype(np.float32), img.affine

    def compute_frame_metrics(self, arr: np.ndarray, affine_ras: np.ndarray, thresholds=(0.5, 0.1)) -> dict:
        t_high, t_low = max(thresholds), min(thresholds)
        voxel_mm3 = float(np.abs(np.linalg.det(affine_ras[:3, :3])))

        mask_high = arr >= t_high
        mask_low = arr >= t_low
        mask_band = mask_low & (~mask_high)

        occ_high_mm3 = round(float(np.sum(mask_high)) * voxel_mm3, 3)
        occ_low_mm3 = round(float(np.sum(mask_low)) * voxel_mm3, 3)
        occ_band_mm3 = round(float(np.sum(mask_band)) * voxel_mm3, 3)
        density_sum = round(float(np.sum(arr)), 4)

        _, n_comp_high = cc_label(mask_high)
        _, n_comp_low = cc_label(mask_low)

        bounds_ras, bounds_godot = None, None
        if np.any(mask_low):
            coords = np.argwhere(mask_low)
            corners_vox = np.array([coords.min(axis=0), coords.max(axis=0)])
            corners_mm = nib.affines.apply_affine(affine_ras, corners_vox)
            corners_gd = ras_mm_to_godot(corners_mm, self.brain_center_ras_mm, self.scale)
            bounds_ras = {"min_mm": corners_mm.min(axis=0).tolist(), "max_mm": corners_mm.max(axis=0).tolist()}
            bounds_godot = {"min": corners_gd.min(axis=0).tolist(), "max": corners_gd.max(axis=0).tolist()}

        return {
            "thresholds": {"primary": t_high, "envelope": t_low},
            "envelope_definition": f"cumulative (c >= {t_low}); band [{t_low}, {t_high}) reported separately",
            "occupancy_c_ge_0.5_mm3": occ_high_mm3,
            "occupancy_c_ge_0.1_mm3": occ_low_mm3,
            "occupancy_band_0.1_to_0.5_mm3": occ_band_mm3,
            "dimensionless_density_sum": density_sum,
            "connected_components": {"c_ge_0.5": int(n_comp_high), "c_ge_0.1": int(n_comp_low)},
            "spatial_bounds_ras_mm": bounds_ras,
            "spatial_bounds_godot": bounds_godot,
        }

    def get_or_build_frame_glb(
        self,
        scenario_id: str,
        frame_id: str,
        file_path: str,
        affine_ras: np.ndarray,
        raw_shape: tuple = None,
        thresholds=(0.5, 0.1),
        step_size: int = 1,
        smooth_sigma: float = 0.4,
        force_rebuild: bool = False,
    ) -> dict:
        t0 = time.perf_counter()
        tracemalloc.start()

        src_hash = compute_file_sha256(file_path)
        t_high, t_low = max(thresholds), min(thresholds)
        cache_key = hashlib.sha256(
            f"{src_hash}_{t_high}_{t_low}_{step_size}_{smooth_sigma}_{self.scale}_{self.brain_center_ras_mm.tolist()}".encode()
        ).hexdigest()[:12]

        out_glb = os.path.join(self.cache_dir, f"{scenario_id}__{frame_id}__{cache_key}.glb")

        if os.path.exists(out_glb) and not force_rebuild:
            scene = trimesh.load(out_glb)
            verts = sum(len(g.vertices) for g in scene.geometry.values()) if isinstance(scene, trimesh.Scene) else len(scene.vertices)
            faces = sum(len(g.faces) for g in scene.geometry.values()) if isinstance(scene, trimesh.Scene) else len(scene.faces)
            _, peak_bytes = tracemalloc.get_traced_memory()
            tracemalloc.stop()
            return {
                "cache_hit": True,
                "has_mesh": True,
                "glb_path": out_glb,
                "generation_or_load_ms": round((time.perf_counter() - t0) * 1000.0, 2),
                "glb_size_kb": round(os.path.getsize(out_glb) / 1024.0, 2),
                "vertices": int(verts),
                "faces": int(faces),
                "peak_memory_mb": round(peak_bytes / (1024 * 1024), 2),
                "source_sha256": src_hash,
            }

        arr, aff = self.load_scalar_volume(file_path, affine_ras=affine_ras, raw_shape=raw_shape)

        scene = trimesh.Scene()
        # استخدام تسميات علمية واضحة بدون ادعاء خلايا حية
        m_low = extract_surface_mesh(
            arr >= t_low, aff, self.brain_center_ras_mm,
            rgba_float=[0.12, 0.72, 1.00, 0.28],
            name=f"Density_Isosurface_{t_low}",
            step_size=step_size, smooth_sigma=smooth_sigma, scale=self.scale
        )
        m_high = extract_surface_mesh(
            arr >= t_high, aff, self.brain_center_ras_mm,
            rgba_float=[1.00, 0.30, 0.10, 0.92],
            name=f"Density_Isosurface_{t_high}",
            step_size=step_size, smooth_sigma=smooth_sigma, scale=self.scale
        )

        if m_low is not None:
            scene.add_geometry(m_low, node_name=f"Density_Isosurface_{t_low}", geom_name=f"Density_Isosurface_{t_low}")
        if m_high is not None:
            scene.add_geometry(m_high, node_name=f"Density_Isosurface_{t_high}", geom_name=f"Density_Isosurface_{t_high}")

        if len(scene.geometry) == 0:
            _, peak_bytes = tracemalloc.get_traced_memory()
            tracemalloc.stop()
            return {
                "cache_hit": False,
                "has_mesh": False,
                "glb_path": None,
                "note": "Empty isosurface (>=10 voxels threshold not met); no fake mesh emitted.",
                "generation_or_load_ms": round((time.perf_counter() - t0) * 1000.0, 2),
                "glb_size_kb": 0.0,
                "vertices": 0,
                "faces": 0,
                "peak_memory_mb": round(peak_bytes / (1024 * 1024), 2),
                "source_sha256": src_hash,
            }

        scene.export(out_glb)
        verts = sum(len(g.vertices) for g in scene.geometry.values())
        faces = sum(len(g.faces) for g in scene.geometry.values())
        _, peak_bytes = tracemalloc.get_traced_memory()
        tracemalloc.stop()

        return {
            "cache_hit": False,
            "has_mesh": True,
            "glb_path": out_glb,
            "generation_or_load_ms": round((time.perf_counter() - t0) * 1000.0, 2),
            "glb_size_kb": round(os.path.getsize(out_glb) / 1024.0, 2),
            "vertices": int(verts),
            "faces": int(faces),
            "peak_memory_mb": round(peak_bytes / (1024 * 1024), 2),
            "source_sha256": src_hash,
        }

    def build_timeline_from_manifest(
        self,
        v17_root: str,
        out_manifest_path: str,
        build_glbs: bool = True,
        step_size: int = 1,
    ) -> dict:
        with open(os.path.join(v17_root, "manifest_v17.json"), "r", encoding="utf-8") as f:
            m17 = json.load(f)

        crop_shape = tuple(m17["spatial_contract_v17"]["crop_shape"])
        crop_affine = np.array(m17["spatial_contract_v17"]["crop_affine_ras"], dtype=np.float64)

        scenarios_out = {}
        perf_records = []

        for scenario_id, s_data in m17["scenarios"]["ai"].items():
            frames_out = []
            segments_out = []

            for idx, kf in enumerate(s_data["keyframes"]):
                rel_raw = kf["file"]
                abs_raw = os.path.join(v17_root, rel_raw)
                event_name = kf.get("event", None)
                step_val = kf.get("step", None)
                frame_id = f"event_{event_name}" if event_name else f"step_{int(step_val):03d}"

                arr, aff = self.load_scalar_volume(abs_raw, affine_ras=crop_affine, raw_shape=crop_shape)
                metrics = self.compute_frame_metrics(arr, aff, thresholds=(0.5, 0.1))

                mesh_info = None
                if build_glbs:
                    mesh_info = self.get_or_build_frame_glb(
                        scenario_id=scenario_id, frame_id=frame_id,
                        file_path=abs_raw, affine_ras=crop_affine, raw_shape=crop_shape,
                        step_size=step_size
                    )
                    perf_records.append({"scenario": scenario_id, "frame": frame_id, **mesh_info})

                frame_entry = {
                    "frame_index": idx,
                    "frame_id": frame_id,
                    "scenario_id": scenario_id,
                    "time_point": float(kf["model_time"]),
                    "time_unit": "arbitrary_model_time",
                    "step": step_val,
                    "is_computed_keyframe": True,
                    "is_visual_interpolation": False,
                    "treatment_event": event_name,
                    "discontinuous_event": bool(event_name == "immediate_geometric_resection"),
                    "raw_source_file": rel_raw,
                    "source_sha256": kf["sha256"],
                    "metrics": metrics,
                    "mesh_cache": mesh_info,
                }
                frames_out.append(frame_entry)

                if idx > 0:
                    prev = frames_out[idx - 1]
                    # منع التداخل البصري عبر حدث الاستئصال الجراحي اللحظي
                    is_resection_jump = frame_entry["discontinuous_event"]
                    segments_out.append({
                        "from_frame": prev["frame_id"],
                        "to_frame": frame_entry["frame_id"],
                        "from_time": prev["time_point"],
                        "to_time": frame_entry["time_point"],
                        "visual_interpolation_allowed": not is_resection_jump,
                        "reason": "DISCONTINUOUS_RESECTION_EVENT" if is_resection_jump else "CONTINUOUS_PDE_STEP",
                    })

            scenarios_out[scenario_id] = {
                "scenario_id": scenario_id,
                "keyframes_count": len(frames_out),
                "resection_event_meta": s_data.get("resection_event"),
                "frames": frames_out,
                "interpolation_segments": segments_out,
            }

        timeline = {
            "schema_version": "4d_timeline_v2.0",
            "case_id": m17["case_id"],
            "source_type": "Computed_PDE_Keyframes (not actual MRI visits)",
            "layer_naming_policy": {
                "Density_Isosurface_0.5": "c >= 0.5 (high-density simulation core proxy)",
                "Density_Isosurface_0.1": "c >= 0.1 (cumulative outer density envelope; band [0.1, 0.5) tracked in metrics)",
            },
            "coordinate_contract": {
                "crop_shape": list(crop_shape),
                "crop_affine_ras": crop_affine.tolist(),
                "brain_center_ras_mm": self.brain_center_ras_mm.tolist(),
                "scale_mm_to_godot": self.scale,
                "godot_coordinate_system": "Godot_Y_up",
            },
            "scenarios": scenarios_out,
        }

        os.makedirs(os.path.dirname(out_manifest_path), exist_ok=True)
        with open(out_manifest_path, "w", encoding="utf-8") as f:
            json.dump(timeline, f, indent=2, ensure_ascii=False)

        return timeline, perf_records
