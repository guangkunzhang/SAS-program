/* =====================================================================
   02_clean_check.sas
   作用: 读取 raw 数据 + 重命名 + 8 次宏调用
   整合原: mh&cm&ae&cnm recod dup.sas + cm&cnm_mh&ae.sas
   顺序: 第 2 步执行 (前置: 01_setup.sas)
   说明: Sort+rename 只做一次, 字段集为两个原文件 keep 的并集
        (原两个文件各自做了一遍 Sort+rename, 且字段不一致)
   ===================================================================== */


/* ---------- 1. 读取 raw 数据 + 筛选 (yn not in "2") ---------- */
proc Sort data=raw.CM out=cm (keep=subjid cmyn cmnum cmterm cmmha cmae cmstdat cmogn cmendat
    CMDose CMPL_TXT CMROUTE_TXT
    where=(cmyn not in ("2")));
    by subjid;
run;

proc Sort data=raw.MH out=mh (keep=subjid mhyn mhspid mhterm mhstdat mhongo mhendat mhcmyn mhcnmyn
    where=(mhyn not in ("2")));
    by subjid;
run;

proc Sort data=raw.AE out=ae (keep=subjid aeyn aesn aeterm aestdat aeongo aeendat aecont_txt
    where=(aeyn not in ("2")));
    by subjid;
run;

proc Sort data=raw.cnm out=cnm (keep=subjid cnmyn cnmnum cnmterm cnmmha cnmae cnmstdat cnmogn cnmendat
    where=(cnmyn not in ("2")));
    by subjid;
run;


/* ---------- 2. 重命名变量 (统一为 *_sep / *_term / *_stdat / *_endat / *_ongo) ---------- */
proc Datasets library=work nolist;
    modify cm;
    rename cmnum = cmsep
           cmmha = cmmhsep
           cmae  = cmaesep
           cmogn = cmongo;
    modify ae;
    rename aesn  = aesep;
    modify cnm;
    rename cnmnum = cnmsep
           cnmmha = cnmmhsep
           cnmae  = cnmaesep
           cnmogn = cnmongo;
    modify mh;
    rename mhspid = mhsep;
quit;


/* ---------- 3. 单域日期清洗 + 重复/冲突标记 ----------
   生成: cm_final / mh_final / ae_final / cnm_final
        (含 multiple_ongoing_flag_gt2 / time_conflict_flag)
*/
%clean_and_flag(prefix=cm,  indsn=cm,  sepvar=cmsep,  termvar=cmterm,
                stdatvar=cmstdat,  endatvar=cmendat,  ongovar=cmongo,  ongoval='1',
                extra_keep=CMDose CMPL_TXT CMROUTE_TXT);

%clean_and_flag(prefix=mh,  indsn=mh,  sepvar=mhsep,  termvar=mhterm,
                stdatvar=mhstdat,  endatvar=mhendat,  ongovar=mhongo,  ongoval='1');

%clean_and_flag(prefix=ae,  indsn=ae,  sepvar=aesep,  termvar=aeterm,
                stdatvar=aestdat,  endatvar=aeendat,  ongovar=aeongo,  ongoval='1');

%clean_and_flag(prefix=cnm, indsn=cnm, sepvar=cnmsep, termvar=cnmterm,
                stdatvar=cnmstdat, endatvar=cnmendat, ongovar=cnmongo, ongoval='1');


/* ---------- 4. 跨域时序核查 ----------
   生成: cm_mh_final / cm_ae_final / cnm_mh_final / cnm_ae_final
        (含 flag_<sub>_start_after_<main>_start 等 3 个 flag)
*/
%cross_check(main_prefix=cm,  sub_prefix=mh,
             maindsn=cm,  subdsn=mh,
             mainsep=cmsep,  subsep=mhsep,
             mainlinkvar=cmmhsep,
             mainstdat=cmstdat, mainendat=cmendat, mainongo=cmongo,
             substdat=mhstdat,  subendat=mhendat,  subongo=mhongo,
             sub_pattern=/MH\d+/,
             sub_extra_keep=mhcmyn mhcnmyn);

%cross_check(main_prefix=cm,  sub_prefix=ae,
             maindsn=cm,  subdsn=ae,
             mainsep=cmsep,  subsep=aesep,
             mainlinkvar=cmaesep,
             mainstdat=cmstdat, mainendat=cmendat, mainongo=cmongo,
             substdat=aestdat,  subendat=aeendat,  subongo=aeongo,
             sub_pattern=/AE\d+/,
             sub_extra_keep=aecont_txt);

%cross_check(main_prefix=cnm, sub_prefix=mh,
             maindsn=cnm, subdsn=mh,
             mainsep=cnmsep, subsep=mhsep,
             mainlinkvar=cnmmhsep,
             mainstdat=cnmstdat, mainendat=cnmendat, mainongo=cnmongo,
             substdat=mhstdat,  subendat=mhendat,  subongo=mhongo,
             sub_pattern=/MH\d+/,
             sub_extra_keep=mhcmyn mhcnmyn);

%cross_check(main_prefix=cnm, sub_prefix=ae,
             maindsn=cnm, subdsn=ae,
             mainsep=cnmsep, subsep=aesep,
             mainlinkvar=cnmaesep,
             mainstdat=cnmstdat, mainendat=cnmendat, mainongo=cnmongo,
             substdat=aestdat,  subendat=aeendat,  subongo=aeongo,
             sub_pattern=/AE\d+/,
             sub_extra_keep=aecont_txt);
