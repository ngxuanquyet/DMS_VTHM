# Dựng Thần Tài nhắc chấm công ngày Tết: python3 tool/festive/gen_than_tai.py assets/animations/animation_new_year/than_tai_nhac_cham_cong.json tool/festive/than_tai_lo_dau.json
# (file thứ hai: chỉ phần đầu, cho nút menu nổi — dựng tiếp thành WebP bằng render.sh)
import json,re,math,sys
OUT='#5A1010'; RED='#E3342B'; RED_D='#B81F1F'; RED_L='#FF6A55'
GOLD='#FFC93C'; GOLD_D='#E79A16'; GOLD_L='#FFF0A8'; SKIN='#FFD8B0'; SKIN_D='#F3B27E'; HAIR='#33211F'; HAIR_L='#5E403A'
W=15
def rgb(h): return [round(int(h[i:i+2],16)/255,4) for i in(1,3,5)]+[1]
def st(v): return {"a":0,"k":v}
def path(d):
    t=re.findall(r'[MLCQZ]|-?\d+\.?\d*',d); out=[]; i=0; cur=None; cmd=None
    def new(p): out.append({"v":[p],"i":[[0,0]],"o":[[0,0]],"c":False})
    while i<len(t):
        if t[i].isalpha(): cmd=t[i]; i+=1
        if cmd=='Z':
            s=out[-1]; s['c']=True
            if len(s['v'])>1 and math.dist(s['v'][0],s['v'][-1])<.01:
                s['i'][0]=s['i'][-1]; [s[k].pop() for k in 'vio']
            continue
        n={'M':2,'L':2,'Q':4,'C':6}[cmd]; a=[float(x) for x in t[i:i+n]]; i+=n
        if cmd=='M': new(a); cur=a; cmd='L'; continue
        s=out[-1]; e=a[-2:]
        if cmd=='L': c1,c2=cur,e
        elif cmd=='C': c1,c2=a[:2],a[2:4]
        else: q=a[:2]; c1=[cur[k]+2/3*(q[k]-cur[k]) for k in(0,1)]; c2=[e[k]+2/3*(q[k]-e[k]) for k in(0,1)]
        s['o'][-1]=[round(c1[k]-cur[k],2) for k in(0,1)]
        s['v'].append(e); s['i'].append([round(c2[k]-e[k],2) for k in(0,1)]); s['o'].append([0,0]); cur=e
    return [{"ty":"sh","ks":st(s)} for s in out]
def el(x,y,rx,ry): return [{"ty":"el","p":st([x,y]),"s":st([rx*2,ry*2])}]
def g(sh,fill=None,stroke=None,w=W,op=100,name=''):
    it=list(sh)
    if stroke: it.append({"ty":"st","c":st(rgb(stroke)),"o":st(100),"w":st(w),"lc":2,"lj":2})
    if fill: it.append({"ty":"fl","c":st(rgb(fill)),"o":st(100),"r":1})
    it.append({"ty":"tr","p":st([0,0]),"a":st([0,0]),"s":st([100,100]),"r":st(0),"o":st(op),"sk":st(0),"sa":st(0)})
    return {"ty":"gr","nm":name,"it":it}
def kf(ks):
    """[(t,val)] nội suy êm; val số hoặc list"""
    r=[]
    for n,(t,v) in enumerate(ks):
        v=v if isinstance(v,list) else [v]; k={"t":t,"s":v}
        if n<len(ks)-1: d=len(v); k["i"]={"x":[.6]*d,"y":[1]*d}; k["o"]={"x":[.4]*d,"y":[0]*d}
        r.append(k)
    return {"a":1,"k":r}
layers=[]; ids={}
def layer(nm,shapes,piv,parent=None,r=None,s=None,p=None,o=None):
    """shapes: dưới -> trên. Toạ độ vẽ = toạ độ khung 1080."""
    ids[nm]=len(ids)+1
    L={"ddd":0,"ind":ids[nm],"ty":4,"nm":nm,"sr":1,"ks":{"o":o or st(100),"r":r or st(0),"p":p or st(piv+[0]),"a":st(piv+[0]),"s":s or st([100,100,100])},
       "ao":0,"shapes":shapes[::-1],"ip":0,"op":180,"st":0,"bm":0}
    if parent: L["_p"]=parent
    layers.append(L)
def pos(piv,ks): return kf([(t,[piv[0]+dx,piv[1]+dy,0]) for t,dx,dy in ks])

# ---- nền
layer('nen',[g(el(545,567,355,355),'#FFD54F'),g(el(545,567,290,290),'#FFE58A',op=60)],[545,567])
# ---- xu rơi phía sau
def coin(nm,x,y0,y1,t0,sz,span=80):
    c=[g(el(x,0,sz,sz),GOLD,OUT,10),g(el(x,0,sz*.72,sz*.72),None,GOLD_D,6),
       g(path(f"M{x-sz*.24} {-sz*.24} L{x+sz*.24} {-sz*.24} L{x+sz*.24} {sz*.24} L{x-sz*.24} {sz*.24} Z"),OUT)]
    t1=t0+span; f=span/4
    layer(nm,c,[x,0],p={"a":1,"k":[{"t":t0,"s":[x,y0,0],"i":{"x":.8,"y":.8},"o":{"x":.4,"y":.1}},{"t":t1,"s":[x,y1,0]}]},
      s=kf([(t0,[100,100,100]),(int(t0+f),[25,100,100]),(int(t0+2*f),[100,100,100]),(int(t0+3*f),[25,100,100]),(t1,[100,100,100])]),
      o=kf([(t0,0),(t0+8,100),(t1-14,100),(t1,0)]),r=kf([(t0,-15),(t1,20)]))
coin('xu 1',240,120,480,5,34); coin('xu 2',905,150,640,40,38); coin('xu 3',800,60,470,95,30)
coin('xu 4',170,170,500,92,30); coin('xu 5',960,330,760,98,28)
# ---- thân
B=[540,900]
br=kf([(0,[100,100,100]),(30,[100.8,101.6,100]),(60,[100,100,100]),(90,[100.8,101.6,100]),(120,[100,100,100]),(150,[100.8,101.6,100]),(180,[100,100,100])])
robe="M400 600 C340 620 305 660 296 730 L284 845 C350 905 450 930 545 930 C640 930 735 905 800 842 L782 720 C770 655 725 615 670 600 Z"
layer('than',[g(path(robe),RED),
  g(path("M670 600 C725 615 770 655 782 720 L800 842 C735 905 640 930 545 930 C660 890 715 790 670 600 Z"),RED_D),
  g(path("M286 822 C360 880 450 902 545 902 C640 902 730 880 798 820 L800 842 C735 905 640 930 545 930 C450 930 350 905 284 845 Z"),GOLD),
  g(path("M286 822 C360 880 450 902 545 902 C640 902 730 880 798 820"),None,OUT,9),
  g(path("M425 598 C445 680 500 735 585 770 L620 735 C545 705 500 660 482 598 Z"),GOLD,OUT,10),
  g(path("M648 598 C630 660 590 705 515 745 L548 780 C635 735 690 680 703 604 Z"),GOLD,OUT,10),
  g(path(robe),None,OUT)],B,s=br)
# ---- tay chỉ sang trái: vai (365,690); khẽ chọc về phía ô rồi nhấc lên
P=[365,700]
beat=[];ar=[]
for b in (0,90):
    beat+=[(b,0,0),(b+12,14,0),(b+20,-20,0),(b+30,8,0),(b+38,-20,0),(b+50,0,0)]
    ar+=[(b,0),(b+12,3),(b+20,-2),(b+30,2),(b+38,-2),(b+50,0),(b+66,13),(b+78,13)]
beat.append((180,0,0)); ar.append((180,0))
layer('tay chi',[
  # bàn tay: ngón trỏ duỗi, ba ngón gập, ngón cái
  g(path("M250 628 C225 612 200 616 186 628 L104 632 C78 634 78 668 104 670 L176 672 C172 694 176 716 196 726 C216 736 240 732 256 722 Z"),SKIN,OUT,13),
  g(path("M176 672 C190 668 204 670 212 676"),None,OUT,8),
  g(path("M178 698 C190 692 204 694 212 700"),None,OUT,8),
  g(path("M200 640 C212 652 228 654 240 648"),None,OUT,8),
  # cổ tay áo trong + tay áo rộng
  g(path("M236 606 L262 606 L262 742 L236 742 C228 700 228 650 236 606 Z"),'#FFFFFF',OUT,11),
  g(path("M262 578 C300 590 350 606 400 612 L420 760 C380 790 320 800 258 792 C240 720 242 640 262 578 Z"),RED),
  g(path("M250 740 C310 762 370 750 418 730 L420 760 C380 790 320 800 258 792 Z"),RED_D),
  g(path("M262 578 L300 590 C284 650 284 730 300 795 L258 792 C240 720 242 640 262 578 Z"),GOLD),
  g(path("M300 590 C284 650 284 730 300 795"),None,OUT,9),
  g(path("M400 612 C350 606 300 590 262 578 C242 640 240 720 258 792 C320 800 380 790 420 760"),None,OUT)],
  P,'than',r=kf(ar),p=pos(P,beat))
# ---- tay ôm thỏi vàng
Q=[745,680]
layer('tay om vang',[
  # thỏi vàng
  g(el(588,768,58,44),GOLD,OUT,13),
  g(path("M562 748 C572 738 588 734 602 738"),None,GOLD_L,10),
  g(path("M470 738 C500 778 676 778 706 738 C722 790 690 862 640 866 L536 866 C486 862 454 790 470 738 Z"),GOLD),
  g(path("M706 738 C722 790 690 862 640 866 L590 866 C650 846 676 806 676 766 C690 758 700 748 706 738 Z"),GOLD_D),
  g(path("M496 788 C502 814 514 832 530 840"),None,GOLD_L,11),
  g(path("M470 738 C500 778 676 778 706 738 C722 790 690 862 640 866 L536 866 C486 862 454 790 470 738 Z"),None,OUT,13),
  # bàn tay
  g(path("M700 800 C672 786 636 796 622 812 C606 816 606 838 622 840 C612 850 618 868 634 868 C634 882 650 890 664 884 C684 890 706 884 720 870 Z"),SKIN,OUT,13),
  g(path("M622 840 L652 838"),None,OUT,8),g(path("M634 868 L658 862"),None,OUT,8),
  # tay áo
  g(path("M722 626 C790 650 838 730 836 800 C834 850 780 900 716 908 C694 872 688 818 702 776 C716 770 724 760 722 740 Z"),RED),
  g(path("M790 690 C824 730 838 770 836 800 C834 850 780 900 716 908 L742 900 C800 850 812 770 790 690 Z"),RED_D),
  g(path("M702 776 L738 782 C724 822 730 868 748 902 L716 908 C694 872 688 818 702 776 Z"),GOLD),
  g(path("M738 782 C724 822 730 868 748 902"),None,OUT,9),
  g(path("M722 626 C790 650 838 730 836 800 C834 850 780 900 716 908 C694 872 688 818 702 776"),None,OUT)],
  Q,'than',r=kf([(0,0),(30,-2.5),(60,0),(90,-2.5),(120,0),(150,-2.5),(180,0)]))
# ---- đầu
H=[540,610]
layer('dau',[],H,'than',r=kf([(0,0),(20,-4),(40,-4),(66,4),(90,0),(110,-4),(130,-4),(156,4),(180,0)]),
  p=pos(H,[(0,0,0),(30,0,-6),(60,0,0),(90,0,0),(120,0,-6),(150,0,0),(180,0,0)]))
def wing(nm,sx,piv,ph):
    X=lambda x:540+sx*(x-540)
    d=lambda pts:' '.join(p if p.isalpha() else p for p in pts)
    def m(s):
        o=[];xy=0
        for tk in re.findall(r'[MLCQZ]|-?\d+\.?\d*',s):
            if tk.isalpha(): o.append(tk); xy=0
            else: o.append(str(X(float(tk))) if xy%2==0 else tk); xy+=1
        return ' '.join(o)
    layer(nm,[g(path(m("M715 268 C760 226 850 206 905 226 C940 240 938 284 902 296 C848 314 764 310 715 292 Z")),RED,OUT,13),
      g(path(m("M752 270 C790 244 850 234 890 246 C908 254 906 270 890 276 C848 288 790 288 752 270 Z")),None,GOLD,9)],
      piv,'dau',r=kf([(t,(a if sx>0 else -a)) for t,a in [(0,0),(14,-9),(28,6),(42,-4),(56,0),(90,0),(104,-9),(118,6),(132,-4),(146,0),(180,0)]]))
wing('canh chuon trai',-1,[372,282],0); wing('canh chuon phai',1,[708,282],0)
layer('mat',[
  # tai
  g(path("M392 402 C352 384 334 420 342 462 C348 500 366 530 392 516 Z"),SKIN,OUT,13),
  g(path("M688 402 C728 384 746 420 738 462 C732 500 714 530 688 516 Z"),SKIN_D,OUT,13),
  g(path("M374 424 C362 430 360 450 368 466"),None,OUT,7),g(path("M706 424 C718 430 720 450 712 466"),None,OUT,7),
  # mặt
  g(path("M382 330 L698 330 C708 400 708 470 690 520 C664 590 600 616 540 616 C480 616 416 590 390 520 C372 470 372 400 382 330 Z"),SKIN),
  g(path("M668 330 L698 330 C708 400 708 470 690 520 C664 590 600 616 540 616 C640 580 684 470 668 330 Z"),SKIN_D),
  g(path("M382 330 L698 330 C708 400 708 470 690 520 C664 590 600 616 540 616 C480 616 416 590 390 520 C372 470 372 400 382 330 Z"),None,OUT),
  g(el(426,482,30,20),'#FF8A7A',op=75),g(el(654,482,30,20),'#FF8A7A',op=75)],[540,480],'dau')
# râu cằm
layer('rau',[
  g(path("M394 508 C392 566 412 622 436 664 C444 628 440 590 424 552 C414 532 404 518 394 508 Z"),HAIR,OUT,10),
  g(path("M686 508 C688 566 668 622 644 664 C636 628 640 590 656 552 C666 532 676 518 686 508 Z"),HAIR,OUT,10),
  g(path("M482 596 C510 610 570 610 598 596 C612 640 592 706 540 762 C488 706 468 640 482 596 Z"),HAIR,OUT,13),
  g(path("M512 632 C512 666 522 694 536 718"),None,HAIR_L,8),g(path("M566 634 C566 656 562 674 554 690"),None,HAIR_L,8)],
  [540,590],'dau',r=kf([(0,0),(24,4),(50,-4),(74,3),(90,0),(114,4),(140,-4),(164,3),(180,0)]))
# miệng cười: mở to khi chỉ tay
M=[540,534]
mk=[]
for b in(0,90): mk+=[(b,[90,60,100]),(b+12,[100,115,100]),(b+24,[95,75,100]),(b+38,[104,120,100]),(b+60,[100,100,100]),(b+76,[90,60,100])]
mk.append((180,[90,60,100]))
layer('mieng',[g(path("M496 534 C520 542 560 542 584 534 C584 574 564 590 540 590 C516 590 496 574 496 534 Z"),'#8E1B1B',OUT,9),
  g(path("M514 572 C526 560 554 560 566 572 C558 584 550 586 540 586 C530 586 522 584 514 572 Z"),'#FF7C7C')],M,'dau',s=kf(mk))
layer('ria mep',[g(path("M540 508 C520 490 484 496 464 518 C450 536 434 546 414 542 C426 566 460 570 486 554 C508 540 526 536 540 528 C554 536 572 540 594 554 C620 570 654 566 666 542 C646 546 630 536 616 518 C596 496 560 490 540 508 Z"),HAIR,OUT,8)],
  [540,516],'dau',s=kf([(0,[100,100,100]),(12,[104,96,100]),(24,[100,100,100]),(38,[105,95,100]),(60,[100,100,100]),(90,[100,100,100]),(102,[104,96,100]),(114,[100,100,100]),(128,[105,95,100]),(150,[100,100,100]),(180,[100,100,100])]))
layer('mui',[g(path("M512 476 C508 502 572 502 568 476 C566 458 552 448 540 448 C528 448 514 458 512 476 Z"),SKIN_D),
  g(path("M512 476 C508 502 572 502 568 476"),None,OUT,9),g(el(532,468,8,6),'#FFFFFF',op=80)],[540,470],'dau')
# mắt: liếc sang ô chấm công khi chỉ tay, híp cười khi nhấc tay
def hold(ks): return {"a":1,"k":[{"t":t,"s":[v],"h":1} for t,v in ks]}
look=[(0,-3,0),(12,-8,2),(50,-8,2),(66,0,0),(84,0,0),(102,-8,2),(140,-8,2),(156,0,0),(180,-3,0)]
sq=[]
for b in(0,90): sq+=[(b,[100,100,100]),(b+24,[100,100,100]),(b+27,[100,12,100]),(b+30,[100,100,100]),(b+56,[100,100,100]),(b+59,[100,15,100]),(b+80,[100,15,100]),(b+83,[100,100,100])]
sq.append((180,[100,100,100]))
for nm,x in(('trai',468),('phai',612)):
    layer('mat '+nm,[g(el(x,438,19,27),OUT),g(el(x-5,428,7,9),'#FFFFFF'),g(el(x+6,448,4,5),'#FFFFFF',op=80)],[x,438],'dau',s=kf(sq),p=pos([x,438],look),
      o=hold([(0,100),(59,0),(80,100),(149,0),(170,100)]))
    layer('mat cuoi '+nm,[g(path(f"M{x-25} 448 C{x-14} 420 {x+14} 420 {x+25} 448"),None,OUT,13)],[x,438],'dau',
      o=hold([(0,0),(59,100),(80,0),(149,100),(170,0)]))
bw=[(0,0,0),(12,0,-4),(24,0,2),(38,0,-4),(60,0,0),(90,0,0),(102,0,-4),(114,0,2),(128,0,-4),(150,0,0),(180,0,0)]
layer('long may',[g(path("M428 396 C444 372 484 370 506 390 C482 388 454 390 428 396 Z"),HAIR,HAIR,9),
  g(path("M652 396 C636 372 596 370 574 390 C598 388 626 390 652 396 Z"),HAIR,HAIR,9)],[540,386],'dau',p=pos([540,386],bw))
# ---- mũ
layer('mu',[
  g(path("M432 262 C420 170 470 96 540 92 C610 96 660 170 648 262 Z"),RED),
  g(path("M590 108 C640 140 656 200 648 262 L600 262 C616 210 612 150 590 108 Z"),RED_D),
  g(path("M466 200 C472 162 490 136 512 122"),None,RED_L,12),
  g(path("M432 262 C420 170 470 96 540 92 C610 96 660 170 648 262"),None,OUT),
  g(path("M366 336 C356 280 392 236 450 232 C490 230 516 214 540 194 C564 214 590 230 630 232 C688 236 724 280 714 336 Z"),RED),
  g(path("M630 232 C688 236 724 280 714 336 L664 336 C680 296 666 256 630 232 Z"),RED_D),
  g(path("M388 296 C392 270 414 256 452 254 C492 252 518 238 540 220 C562 238 588 252 628 254 C666 256 688 270 692 296"),None,GOLD,10),
  g(path("M366 336 C356 280 392 236 450 232 C490 230 516 214 540 194 C564 214 590 230 630 232 C688 236 724 280 714 336 Z"),None,OUT),
  g(path("M360 306 C480 332 600 332 720 306 C728 322 728 340 720 354 C600 380 480 380 360 354 C352 340 352 322 360 306 Z"),GOLD,OUT,13),
  g(path("M380 326 C420 336 450 340 480 342"),None,GOLD_L,8),
  g(el(540,312,42,42),GOLD,OUT,12),g(el(540,312,24,24),'#23B26D',OUT,8),g(el(532,304,7,7),'#D6FFE8'),
  g(el(540,88,20,20),GOLD,OUT,11)],[540,330],'dau')
# ---- lấp lánh
def spark(nm,x,y,r,t0,par=None):
    q=r*.22
    layer(nm,[g(path(f"M{x} {y-r} Q{x+q*.5} {y-q*.5} {x+r} {y} Q{x+q*.5} {y+q*.5} {x} {y+r} Q{x-q*.5} {y+q*.5} {x-r} {y} Q{x-q*.5} {y-q*.5} {x} {y-r} Z"),'#FFFFFF',GOLD_D,5)],[x,y],par,
     s=kf([(t0,[0,0,100]),(t0+10,[100,100,100]),(t0+24,[0,0,100]),(t0+90,[0,0,100]),(t0+100,[100,100,100]),(t0+114,[0,0,100])]),r=kf([(t0,0),(t0+24,60),(t0+90,0),(t0+114,60)]))
spark('sao 1',482,746,32,14,'tay om vang'); spark('sao 2',690,744,24,34,'tay om vang'); spark('sao 3',560,300,22,50,'dau')
# đầu ra: Lottie xếp trên -> dưới
for L in layers:
    if '_p' in L: L['parent']=ids[L.pop('_p')]
def write(path,nm,ls):
    json.dump({"v":"5.9.6","fr":30,"ip":0,"op":180,"w":1080,"h":1080,"nm":nm,"ddd":0,"assets":[],"layers":ls[::-1],"markers":[]},open(path,'w'),separators=(',',':'),ensure_ascii=False)
write(sys.argv[1],"Than Tai nhac cham cong",layers)
D=ids['dau']
write(sys.argv[2],"Than Tai lo dau",[{**L,"shapes":[]} if L['nm']=='than' else L for L in layers
    if L['nm'] in('than','dau') or (L.get('parent')==D and L['nm'] not in('rau','sao 3'))])
