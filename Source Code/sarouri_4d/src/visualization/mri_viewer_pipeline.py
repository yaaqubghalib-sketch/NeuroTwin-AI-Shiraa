import os
import json
import numpy as np
import nibabel as nib
import matplotlib.pyplot as plt
from src.medical_io.nifti_loader import load_canonical_nifti
from src.geometry.mesh_builder import ras_mm_to_godot, godot_to_ras_mm


class MRIViewerPipeline:
    """
    خط بيانات العرض الطبي ثلاثي المحاور (Axial / Coronal / Sagittal) مع ربط المؤشر المتزامن
    بين الشرائح ثنائية الأبعاد وموضع المجسم ثلاثي الأبعاد في Godot (بند 7).
    """

    def __init__(self, modality_paths: dict, overlays: dict = None, scale: float = 0.01):
        self.modalities = {k: load_canonical_nifti(p) for k, p in modality_paths.items()}
        ref = next(iter(self.modalities.values()))
        self.affine = ref["affine"]
        self.shape = ref["shape"]
        self.spacing = ref["voxel_sizes_mm"]
        self.scale = scale

        self.overlays = {}
        if overlays:
            for name, path in overlays.items():
                if path and os.path.exists(path):
                    ov = load_canonical_nifti(path)
                    if ov["shape"] == self.shape and np.allclose(ov["affine"], self.affine, atol=1e-3):
                        self.overlays[name] = ov["data"]

        # حساب مركز الدماغ من T1 أو أول وسيط متاح
        base_vol = self.modalities.get("T1", ref)["data"]
        pos = base_vol[base_vol > 0]
        brain_bin = (base_vol > np.percentile(pos, 5)) if (len(pos) > 0 and np.ptp(pos) > 0) else (base_vol > 0)
        c_vox = np.argwhere(brain_bin).mean(axis=0) if np.any(brain_bin) else ((np.array(self.shape) - 1) / 2.0)
        self.brain_center_ras_mm = nib.affines.apply_affine(self.affine, c_vox)

    def voxel_to_world_and_godot(self, i: int, j: int, k: int) -> dict:
        """تحويل فوكسل من أي شريحة إلى الإحداثيات الفيزيائية RAS وإحداثيات Godot 3D."""
        ras_mm = nib.affines.apply_affine(self.affine, np.array([i, j, k], dtype=np.float64))
        godot_xyz = ras_mm_to_godot(ras_mm[None, :], self.brain_center_ras_mm, scale=self.scale)[0]
        return {
            "voxel_ijk": [int(i), int(j), int(k)],
            "ras_mm": [round(float(x), 3) for x in ras_mm],
            "godot_xyz": [round(float(x), 4) for x in godot_xyz],
        }

    def godot_to_voxel(self, godot_xyz: list) -> dict:
        """تحويل نقرة من Godot 3D إلى فهرس الشرائح الثلاث (Sagittal=i, Coronal=j, Axial=k)."""
        ras_mm = godot_to_ras_mm(np.array([godot_xyz], dtype=np.float64), self.brain_center_ras_mm, scale=self.scale)[0]
        inv_aff = np.linalg.inv(self.affine)
        vox = nib.affines.apply_affine(inv_aff, ras_mm)
        ijk = [int(np.clip(round(v), 0, s - 1)) for v, s in zip(vox, self.shape)]
        return {
            "godot_xyz": [round(float(x), 4) for x in godot_xyz],
            "ras_mm": [round(float(x), 3) for x in ras_mm],
            "voxel_ijk": ijk,
        }

    def get_plane_slice(self, volume: np.ndarray, plane: str, idx: int) -> tuple:
        sx, sy, sz = self.spacing
        if plane == "axial":
            sl = np.rot90(volume[:, :, idx])
            aspect, labels = sy / sx, {"top": "A", "bottom": "P", "left": "L", "right": "R"}
        elif plane == "coronal":
            sl = np.rot90(volume[:, idx, :])
            aspect, labels = sz / sx, {"top": "S", "bottom": "I", "left": "L", "right": "R"}
        elif plane == "sagittal":
            sl = np.rot90(volume[idx, :, :])
            aspect, labels = sz / sy, {"top": "S", "bottom": "I", "left": "P", "right": "A"}
        else:
            raise ValueError(f"مستوى غير معروف: {plane}")
        return sl, aspect, labels

    def export_triplanar_snapshot(
        self,
        modality_name: str,
        ijk: tuple,
        out_png_path: str,
        out_json_path: str,
        overlay_name: str = None,
        overlay_alpha: float = 0.5,
    ) -> dict:
        vol = self.modalities[modality_name]["data"]
        pos = vol[vol > 0]
        vmin, vmax = (float(np.percentile(pos, 1)), float(np.percentile(pos, 99.5))) if len(pos) > 0 else (0.0, 1.0)

        i, j, k = ijk
        crosshair_info = self.voxel_to_world_and_godot(i, j, k)
        planes_spec = [("axial", k, (i, self.shape[1] - 1 - j)), ("coronal", j, (i, self.shape[2] - 1 - k)), ("sagittal", i, (j, self.shape[2] - 1 - k))]

        fig, axes = plt.subplots(1, 3, figsize=(15, 5))
        planes_meta = {}
        for ax, (pname, s_idx, (cx, cy)) in zip(axes, planes_spec):
            sl, aspect, lbls = self.get_plane_slice(vol, pname, s_idx)
            ax.imshow(sl, cmap="gray", vmin=vmin, vmax=vmax, aspect=aspect)

            if overlay_name and overlay_name in self.overlays:
                ov_sl, _, _ = self.get_plane_slice(self.overlays[overlay_name], pname, s_idx)
                cmap = "hot" if "uncertainty" in overlay_name.lower() else "jet"
                ax.imshow(np.ma.masked_where(ov_sl <= 0.05, ov_sl), cmap=cmap, alpha=overlay_alpha, aspect=aspect)

            # رسم مؤشر التقاطع المتزامن (Crosshair)
            ax.axvline(cx, color="#00ff88", linestyle="--", linewidth=1.0, alpha=0.85)
            ax.axhline(cy, color="#00ff88", linestyle="--", linewidth=1.0, alpha=0.85)
            ax.set_title(f"{pname.upper()} (idx={s_idx}) | {lbls['left']}-{lbls['right']} / {lbls['top']}-{lbls['bottom']}")
            ax.axis("off")

            planes_meta[pname] = {"slice_index": int(s_idx), "aspect_ratio": round(aspect, 4), "orientation_labels": lbls}

        os.makedirs(os.path.dirname(out_png_path), exist_ok=True)
        plt.tight_layout()
        plt.savefig(out_png_path, dpi=140)
        plt.show()

        viewer_meta = {
            "modality": modality_name,
            "windowing_p1_p99": [round(vmin, 2), round(vmax, 2)],
            "overlay": overlay_name,
            "linked_crosshair": crosshair_info,
            "planes": planes_meta,
            "brain_center_ras_mm": self.brain_center_ras_mm.tolist(),
        }
        with open(out_json_path, "w", encoding="utf-8") as f:
            json.dump(viewer_meta, f, indent=2, ensure_ascii=False)
        return viewer_meta
