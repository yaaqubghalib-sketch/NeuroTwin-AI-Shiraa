"""NeuroTwin AI / YemenX: versioned research-only BraTS inference.
Requires aligned, skull-stripped, axis-aligned 1 mm BraTS 2021 grid.
No DICOM, registration, clinical validation, or probability calibration.
"""
import argparse, hashlib, json, time, platform, shutil, tempfile
from pathlib import Path
from contextlib import nullcontext
import numpy as np
ORDER=('t1ce','t1','t2','flair')
REGIONS=('WT','TC','ET')
ROI=(240,240,160)

def sha(p):
    h=hashlib.sha256()
    with Path(p).open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''): h.update(b)
    return h.hexdigest()
def write(p,obj): Path(p).write_text(json.dumps(obj,indent=2,allow_nan=False),encoding='utf-8')
def require(condition,msg):
    if not condition: raise ValueError(msg)
def entropy(p):
    p=np.asarray(p,dtype=np.float32); q=np.clip(p,1e-7,1-1e-7)
    return np.where((p==0)|(p==1),0,-q*np.log2(q)-(1-q)*np.log2(1-q)).astype(np.float32)
def labels(p,brain):
    tc,wt,et=p>=.5
    y=np.where(et,4,np.where(tc,1,np.where(wt,2,0))).astype(np.uint8); y[~brain]=0
    return y
def masks(y): return {'WT':y>0,'TC':np.isin(y,(1,4)),'ET':y==4}
def geometry(mask,aff):
    idx=np.where(mask); n=len(idx[0]); vol=n*abs(np.linalg.det(aff[:3,:3]))/1000
    if not n: return {'volume_cm3':0.,'centroid_ras_mm':None,'bbox_voxel_inclusive':None,'bbox_ras_mm':None}
    center=np.array([a.mean() for a in idx]); lo=np.array([a.min() for a in idx]); hi=np.array([a.max() for a in idx])
    return {'volume_cm3':float(vol),'centroid_ras_mm':(aff[:3,:3]@center+aff[:3,3]).tolist(),'bbox_voxel_inclusive':np.stack([lo,hi]).tolist(),'bbox_ras_mm':np.stack([aff[:3,:3]@lo+aff[:3,3],aff[:3,:3]@hi+aff[:3,3]]).tolist()}
def metrics(pred,gt,spacing=(1,1,1)):
    from scipy.ndimage import binary_erosion, distance_transform_edt, label
    p=np.asarray(pred,bool); g=np.asarray(gt,bool); tp=int(np.count_nonzero(p&g)); fp=int(np.count_nonzero(p&~g)); fn=int(np.count_nonzero(~p&g)); a=tp+fp; b=tp+fn; v=float(np.prod(spacing)/1000)
    d={'dice':2*tp/(a+b) if a+b else 1.,'iou':tp/(tp+fp+fn) if tp+fp+fn else 1.,'precision':tp/a if a else None,'recall':tp/b if b else None,'fp_cm3':fp*v,'fn_cm3':fn*v,'absolute_volume_error_cm3':abs(a-b)*v,'relative_volume_error':(a-b)/b if b else None,'pred_components':int(label(p)[1]),'gt_components':int(label(g)[1]),'empty_mismatch':bool(a==0)!=bool(b==0)}
    if a and b:
        ps=p&~binary_erosion(p); gs=g&~binary_erosion(g)
        x=distance_transform_edt(~gs,sampling=spacing)[ps]; y=distance_transform_edt(~ps,sampling=spacing)[gs]
        d.update(hd95_mm=float(max(np.percentile(x,95),np.percentile(y,95))),assd_mm=float((x.sum()+y.sum())/(len(x)+len(y))))
    else: d.update(hd95_mm=0. if not a and not b else None,assd_mm=0. if not a and not b else None)
    return d
def load_lps(path,reference=False,expected_shape=(240,240,155)):
    import nibabel as nib
    im=nib.load(str(path)); require(len(im.shape)==3,'Expected 3D NIfTI: '+str(path))
    require(np.isfinite(im.affine).all(),'Nonfinite affine')
    im=im.as_reoriented(nib.orientations.ornt_transform(nib.orientations.io_orientation(im.affine),nib.orientations.axcodes2ornt(('L','P','S'))))
    require(im.shape==expected_shape,'Wrong BraTS shape: '+str(im.shape)); require(np.allclose(im.affine[:3,:3],np.diag([-1,-1,1]),atol=1e-5,rtol=0),'Not axis-aligned 1 mm LPS')
    a=im.get_fdata(dtype=np.float32); require(np.isfinite(a).all(),'NaN/Inf in input'); require(reference or np.any(a!=0),'Empty MRI channel')
    if reference: require(np.isin(a,[0,1,2,4]).all(),'Unexpected reference labels')
    return a,im.affine.copy()
def save_ras(data,aff,path,dtype):
    import nibabel as nib
    im=nib.as_closest_canonical(nib.Nifti1Image(np.asarray(data,dtype=dtype),aff)); im.set_qform(im.affine,code=1); im.set_sform(im.affine,code=1); nib.save(im,str(path)); return im.affine.copy()
def run_inference(mri_paths,weights,config,output,device='auto',case_id='unknown',model_version='unspecified',state_key='ema',reference=None,dataset_source='user supplied BraTS-style',validation_status='engineering only', expected_shape=(240,240,155)):
    import torch, monai, nibabel as nib
    from monai.networks.nets import SegResNet
    from monai.transforms import NormalizeIntensity
    from monai.inferers import sliding_window_inference
    require(set(mri_paths)==set(ORDER),'Exactly four required MRI channels')
    out=Path(output); require(not out.exists(),'Output already exists; choose a new directory'); out.parent.mkdir(parents=True,exist_ok=True)
    device=torch.device(('cuda:0' if torch.cuda.is_available() else 'cpu') if device=='auto' else device)
    require(device.type in ('cpu','cuda'),'CPU/CUDA only'); require(device.type!='cuda' or torch.cuda.is_available(),'CUDA unavailable; use CPU explicitly')
    t=time.perf_counter(); vols=[]; aff=None
    for mod in ORDER:
        a,b=load_lps(mri_paths[mod],expected_shape=expected_shape); require(aff is None or np.allclose(aff,b,atol=1e-5,rtol=0),'MRI geometry mismatch '+mod); aff=b; vols.append(a)
    raw=np.stack(vols); brain=np.any(raw!=0,axis=0); del vols
    gt=None
    if reference is not None:
        gt,ga=load_lps(reference,True,expected_shape); require(np.allclose(aff,ga,atol=1e-5,rtol=0),'Reference affine mismatch')
    x=np.asarray(NormalizeIntensity(nonzero=True,channel_wise=True)(raw),dtype=np.float32); del raw
    require(np.isfinite(x).all(),'Nonfinite normalized MRI')
    cfg=json.loads(Path(config).read_text())['network_def'].copy(); require(cfg.pop('_target_')=='SegResNet','Unexpected architecture')
    require(cfg['in_channels']==4 and cfg['out_channels']==3,'Unexpected channels')
    obj=torch.load(weights,map_location='cpu',weights_only=True)
    if state_key=='direct': state=obj
    else:
        require(state_key in obj,'Required state key missing: '+state_key); state=obj[state_key]
    model=SegResNet(**cfg); model.load_state_dict(state,strict=True); del obj,state
    model=model.to(device).eval(); amp=torch.autocast('cuda',dtype=torch.float16) if device.type=='cuda' else nullcontext()
    if device.type=='cuda': torch.cuda.reset_peak_memory_stats(device)
    ts=time.perf_counter()
    with torch.inference_mode(),amp:
        logits=sliding_window_inference(torch.from_numpy(np.ascontiguousarray(x))[None],ROI,1,model,overlap=.25,mode='gaussian',sw_device=device,device=torch.device('cpu'))
    p=torch.sigmoid(logits.float()).squeeze(0).numpy(); require(p.shape==(3,*expected_shape) and np.isfinite(p).all(),'Invalid predictions'); del logits,x,model
    if device.type=='cuda': torch.cuda.synchronize(device)
    runtime=time.perf_counter()-ts; peak=torch.cuda.max_memory_allocated(device)/2**30 if device.type=='cuda' else None
    y=labels(p,brain); mm=masks(y); require(not np.any(mm['ET']&~mm['TC']) and not np.any(mm['TC']&~mm['WT']),'Hierarchy failure')
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        q=Path(td)/'outputs'; q.mkdir(); ra=save_ras(y,aff,q/'combined_ras.nii.gz',np.uint8); save_ras(brain,aff,q/'brain_support_ras.nii.gz',np.uint8)
        es={}; stats={}; ev={}
        for r,i in [('TC',0),('WT',1),('ET',2)]:
            save_ras(mm[r],aff,q/f'{r}_ras.nii.gz',np.uint8); sc=p[i].copy(); sc[~brain]=0; save_ras(sc,aff,q/f'score_{r}_ras.nii.gz',np.float32)
            e=entropy(p[i]); e[~brain]=0; es[r]=e; save_ras(e,aff,q/f'uncertainty_{r}_ras.nii.gz',np.float32)
            mi=nib.load(str(q/f'{r}_ras.nii.gz')); stats[r]=geometry(np.asarray(mi.dataobj,dtype=bool),mi.affine)
            if gt is not None:
                g=masks(gt)[r]; ev[r]=metrics(mm[r],g)
                for kind,a in [('TP',mm[r]&g),('FP',mm[r]&~g),('FN',~mm[r]&g),('disagreement',mm[r]^g)]: save_ras(a,aff,q/f'{r}_{kind}_ras.nii.gz',np.uint8)
        save_ras(np.maximum.reduce(list(es.values())),aff,q/'uncertainty_max_ras.nii.gz',np.float32)
        for f in q.glob('*.nii.gz'):
            im=nib.load(str(f)); require(im.shape==expected_shape and nib.aff2axcodes(im.affine)==('R','A','S') and np.allclose(im.affine,ra,atol=1e-5,rtol=0),'Saved geometry mismatch '+f.name)
        meta={'case_id':case_id,'model_version':model_version,'model':'SegResNet','weights_sha256':sha(weights),'checkpoint_sha256':sha(weights),'state_key':state_key,'config_sha256':sha(config),'dataset_source':dataset_source,'input_order':list(ORDER),'input_sha256':{k:sha(v) for k,v in mri_paths.items()},'output_channels':['TC','WT','ET'],'orientation':'RAS','shape':list(expected_shape),'spacing_mm':[1,1,1],'affine':ra.tolist(),'canonical_affine':ra.tolist(),'preprocessing':'Reorient LPS; nonzero channelwise NormalizeIntensity; no registration/resampling','roi':list(ROI),'overlap':.25,'sliding_window_mode':'gaussian','threshold':.5,'postprocessing':'ET > TC > WT label precedence; mask outside union of nonzero MRI support; no component filtering','volumes_cm3':{r:stats[r]['volume_cm3'] for r in REGIONS},'regions':stats,'uncertainty':{'method':'Binary sigmoid entropy, bits; max over channels','calibrated':False,'epistemic_uncertainty_estimated':False,'outside_brain':'not assessed, stored zero','support_file':'brain_support_ras.nii.gz','scores':'raw sigmoid scores; not calibrated; hierarchy repair may change masks'},'reference_seg_used':reference is not None,'reference_sha256':sha(reference) if reference else None,'reference_metrics':ev if reference else None,'validation_status':validation_status,'clinical_use':False,'device':str(device),'inference_seconds':runtime,'total_seconds_before_manifest':time.perf_counter()-t,'gpu_peak_gib':peak,'software':{'python':platform.python_version(),'torch':str(torch.__version__),'monai':str(monai.__version__),'nibabel':str(nib.__version__),'numpy':str(np.__version__)},'output_paths':sorted(f.name for f in q.glob('*.nii.gz'))}
        write(q/'inference_metadata.json',meta); files={f.name:{'sha256':sha(f),'bytes':f.stat().st_size} for f in q.iterdir()}; write(q/'manifest.json',{'case_id':case_id,'model_version':model_version,'files':files}); write(q/'checksums.json',{k:v['sha256'] for k,v in files.items()}|{'manifest.json':sha(q/'manifest.json')}); q.rename(out)
    return meta

def self_test():
    p=np.zeros((3,4,4,4),np.float32); p[2,1,1,1]=.9; p[0,2,2,2]=.7; brain=np.ones((4,4,4),bool); brain[2,2,2]=False
    m=masks(labels(p,brain)); assert m['ET'].sum()==m['TC'].sum()==m['WT'].sum()==1
    assert np.allclose(entropy(np.array([0,.5,1])),[0,1,0]); assert metrics(m['WT'],m['WT'])['dice']==1 and metrics(m['WT'],m['WT'])['hd95_mm']==0
    z=np.zeros_like(m['WT']); assert metrics(z,z)['dice']==1 and metrics(z,m['WT'])['hd95_mm'] is None
    assert geometry(z,np.eye(4))['centroid_ras_mm'] is None; assert geometry(m['WT'],np.eye(4))['centroid_ras_mm']==[1.,1.,1.]
    print('Synthetic hierarchy / entropy / empty masks / geometry / metrics: PASS')
def main():
    ap=argparse.ArgumentParser(); ap.add_argument('--self-test',action='store_true')
    for mod in ORDER: ap.add_argument('--'+mod)
    for k in ('weights','config','output','reference'): ap.add_argument('--'+k)
    ap.add_argument('--device',default='auto'); ap.add_argument('--case-id',default='unknown'); ap.add_argument('--model-version',default='unspecified'); ap.add_argument('--state-key',choices=['ema','model','state_dict','direct'],default='direct'); a=ap.parse_args()
    if a.self_test: self_test(); return
    if not all(getattr(a,k) for k in (*ORDER,'weights','config','output')): ap.error('Four MRI inputs, weights, config and output required')
    print(json.dumps(run_inference({k:getattr(a,k) for k in ORDER},a.weights,a.config,a.output,a.device,a.case_id,a.model_version,a.state_key,a.reference),indent=2))
if __name__=='__main__': main()
