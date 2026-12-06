import os
import json
import numpy as np
import pandas as pd
import SimpleITK as sitk
from src.medical_io.nifti_loader import load_canonical_nifti, compute_brats_volumes, LABEL_SCHEMES


def _normalized_cross_correlation(arr_a: np.ndarray, arr_b: np.ndarray) -> float:
    a = arr_a.ravel().astype(np.float64)
    b = arr_b.ravel().astype(np.float64)
    if a.std() < 1e-8 or b.std() < 1e-8:
        return 0.0
    return float(np.corrcoef(a, b)[0, 1])


def register_visit2_to_visit1(
    t1c_v1_path: str,
    t1c_v2_path: str,
    mask_v2_path: str,
    out_aligned_t1c_path: str,
    out_aligned_mask_path: str,
    iterations: int = 150,
) -> dict:
    fixed = sitk.ReadImage(t1c_v1_path, sitk.sitkFloat32)
    moving = sitk.ReadImage(t1c_v2_path, sitk.sitkFloat32)
    moving_mask = sitk.ReadImage(mask_v2_path, sitk.sitkUInt8)

    identity_t1c = sitk.Resample(moving, fixed, sitk.Transform(), sitk.sitkLinear, 0.0, sitk.sitkFloat32)
    identity_mask = sitk.Resample(moving_mask, fixed, sitk.Transform(), sitk.sitkNearestNeighbor, 0, sitk.sitkUInt8)
    ncc_before = _normalized_cross_correlation(
        sitk.GetArrayFromImage(fixed),
        sitk.GetArrayFromImage(identity_t1c),
    )

    initial_tx = sitk.CenteredTransformInitializer(
        fixed, moving, sitk.Euler3DTransform(),
        sitk.CenteredTransformInitializerFilter.GEOMETRY
    )
    reg = sitk.ImageRegistrationMethod()
    reg.SetMetricAsMattesMutualInformation(numberOfHistogramBins=50)
    reg.SetMetricSamplingStrategy(reg.RANDOM)
    reg.SetMetricSamplingPercentage(0.10)
    reg.SetInterpolator(sitk.sitkLinear)

    reg.SetOptimizerAsRegularStepGradientDescent(
        learningRate=2.0,
        minStep=0.01,
        numberOfIterations=iterations,
        relaxationFactor=0.5,
        gradientMagnitudeTolerance=1e-6,
        estimateLearningRate=sitk.ImageRegistrationMethod.Never,
        maximumStepSizeInPhysicalUnits=2.0,
    )
    reg.SetOptimizerScalesFromPhysicalShift()
    reg.SetShrinkFactorsPerLevel(shrinkFactors=[4, 2, 1])
    reg.SetSmoothingSigmasPerLevel(smoothingSigmas=[2, 1, 0])
    reg.SmoothingSigmasAreSpecifiedInPhysicalUnitsOn()
    reg.SetInitialTransform(initial_tx, inPlace=False)

    final_tx = reg.Execute(fixed, moving)

    aligned_t1c = sitk.Resample(moving, fixed, final_tx, sitk.sitkLinear, 0.0, sitk.sitkFloat32)
    aligned_mask = sitk.Resample(moving_mask, fixed, final_tx, sitk.sitkNearestNeighbor, 0, sitk.sitkUInt8)
    ncc_candidate = _normalized_cross_correlation(
        sitk.GetArrayFromImage(fixed),
        sitk.GetArrayFromImage(aligned_t1c),
    )

    if ncc_candidate >= ncc_before:
        sitk.WriteImage(aligned_t1c, out_aligned_t1c_path)
        sitk.WriteImage(aligned_mask, out_aligned_mask_path)
        ncc_final = ncc_candidate
        status = "aligned_improved"
        params = [round(float(p), 5) for p in final_tx.GetParameters()]
    else:
        sitk.WriteImage(identity_t1c, out_aligned_t1c_path)
        sitk.WriteImage(identity_mask, out_aligned_mask_path)
        ncc_final = ncc_before
        status = "already_aligned_kept_identity"
        params = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0]

    return {
        "registration_type": "Rigid_Euler3D (MattesMI + RegularStepGD)",
        "status": status,
        "ncc_before_alignment": round(ncc_before, 4),
        "ncc_candidate": round(ncc_candidate, 4),
        "ncc_after_alignment": round(ncc_final, 4),
        "transform_parameters": params,
        "optimizer_stop_condition": reg.GetOptimizerStopConditionDescription(),
    }


def compare_visits(
    mask_v1_path: str,
    aligned_mask_v2_path: str,
    reg_report: dict,
    scheme: str,
    visit1_label: str = "Visit 1",
    visit2_label: str = "Visit 2",
) -> tuple:
    """
    مقارنة الزيارتين مع إلزام تحديد scheme صراحةً ('brats2021' أو 'brats2024')
    وربط خريطة الاختلاف ديناميكياً بتصنيفات الإصدار المختار.
    """
    if scheme not in LABEL_SCHEMES:
        raise ValueError(f"يجب تحديد scheme صحيح ({list(LABEL_SCHEMES.keys())})، وصلنا: {scheme}")

    v1 = load_canonical_nifti(mask_v1_path)
    v2 = load_canonical_nifti(aligned_mask_v2_path)

    vols_1 = compute_brats_volumes(v1["data"], v1["affine"], scheme=scheme)
    vols_2 = compute_brats_volumes(v2["data"], v2["affine"], scheme=scheme)

    deltas = {}
    for region in ["WT", "TC", "ET", "RC"]:
        vol1 = vols_1[region]["volume_cm3"]
        vol2 = vols_2[region]["volume_cm3"]
        diff = vol2 - vol1
        pct = ((diff / vol1) * 100.0) if vol1 > 0 else None
        deltas[region] = {
            "visit1_cm3": vol1,
            "visit2_cm3": vol2,
            "delta_cm3": round(diff, 4),
            "delta_percent": round(pct, 2) if pct is not None else None,
        }

    # الإصلاح الحاسم: أخذ تسميات WT من LABEL_SCHEMES[scheme] بدل [1,2,3] الثابتة!
    wt_labels = LABEL_SCHEMES[scheme]["WT"]
    m1_wt = np.isin(v1["data"], wt_labels)
    m2_wt = np.isin(v2["data"], wt_labels)

    diff_map = np.zeros_like(v1["data"], dtype=np.uint8)
    diff_map[m1_wt & m2_wt] = 1
    diff_map[m1_wt & (~m2_wt)] = 2
    diff_map[(~m1_wt) & m2_wt] = 3

    voxel_cm3 = v1["voxel_volume_mm3"] / 1000.0
    spatial_summary = {
        "scheme_used": scheme,
        "wt_labels_used": wt_labels,
        "persistent_cm3": round(float(np.sum(diff_map == 1)) * voxel_cm3, 4),
        "shrunk_cm3": round(float(np.sum(diff_map == 2)) * voxel_cm3, 4),
        "grown_new_cm3": round(float(np.sum(diff_map == 3)) * voxel_cm3, 4),
    }

    report = {
        "label_scheme": scheme,
        "visit1_label": visit1_label,
        "visit2_label": visit2_label,
        "registration_quality": reg_report,
        "volume_deltas": deltas,
        "spatial_difference_WT": spatial_summary,
        "clinical_note": "تغير الحجم المرصود لا يساوي تلقائياً تقدماً أو استجابة سريرية دون مراجعة التسلسلات وتقييم المختص (صفحة 10).",
    }
    return report, diff_map


def load_lumiere_rano_patient(csv_path: str, patient_id: str = "Patient-001") -> list:
    df = pd.read_csv(csv_path)
    sub = df[df["Patient"] == patient_id]
    return sub.to_dict(orient="records")
