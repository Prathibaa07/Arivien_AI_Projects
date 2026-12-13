"""
VISIONGUARD Volume 5 — Model Evaluation Scripts (ARIVIEN)
Run: python VISIONGUARD_Volume5_Evaluation_Scripts.py --gt ground_truth.json --pred predictions.json
Ground truth COCO-style: {"images": [...], "annotations": [{"image_id":1, "bbox":[x,y,w,h], "category_id":1}]}
Predictions: [{"image_id":1, "bbox":[x,y,w,h], "score":0.92, "category_id":1}]
IoU match threshold default 0.5. Do NOT copy example numbers as your result — measure your own dataset.
"""
import json, argparse, math
def iou(a,b):
    x1=max(a[0],b[0]); y1=max(a[1],b[1]); x2=min(a[0]+a[2],b[0]+b[2]); y2=min(a[1]+a[3],b[1]+b[3])
    inter=max(0,x2-x1)*max(0,y2-y1)
    union=a[2]*a[3]+b[2]*b[3]-inter
    return inter/union if union else 0.0
def evaluate(gt_path,pred_path,thr=0.5,conf=0.5):
    gt=json.load(open(gt_path)); pred=json.load(open(pred_path))
    from collections import defaultdict
    gt_by=defaultdict(list); pred_by=defaultdict(list)
    for a in gt.get("annotations",[]): gt_by[a["image_id"]].append(a)
    for p in pred:
        if p.get("score",0)>=conf: pred_by[p["image_id"]].append(p)
    TP=FP=FN=0
    for img_id, gts in gt_by.items():
        preds=pred_by.get(img_id,[])
        used=set()
        for g in gts:
            best=-1; best_iou=0
            for i,p in enumerate(preds):
                if i in used: continue
                v=iou(g["bbox"],p["bbox"])
                if v>best_iou: best_iou=v; best=i
            if best_iou>=thr: TP+=1; used.add(best)
            else: FN+=1
        FP+=len(preds)-len(used)
    P=TP/(TP+FP) if TP+FP else 0; R=TP/(TP+FN) if TP+FN else 0; F1=2*P*R/(P+R) if P+R else 0
    print(f"TP={TP} FP={FP} FN={FN} Precision={P:.3f} Recall={R:.3f} F1={F1:.3f} IoU_thr={thr} Conf={conf}")
    return {"TP":TP,"FP":FP,"FN":FN,"precision":P,"recall":R,"f1":F1}
def threshold_sweep(gt_path,pred_path):
    for t in [0.3,0.4,0.5,0.6,0.7,0.8,0.9]:
        print(f"--- threshold {t} ---"); evaluate(gt_path,pred_path,conf=t)
if __name__=="__main__":
    ap=argparse.ArgumentParser(); ap.add_argument("--gt",required=True); ap.add_argument("--pred",required=True); ap.add_argument("--conf",type=float,default=0.5); ap.add_argument("--sweep",action="store_true")
    a=ap.parse_args()
    if a.sweep: threshold_sweep(a.gt,a.pred)
    else: evaluate(a.gt,a.pred,conf=a.conf)
