/* =====================================================================
   03_lab_cs_all.sas
   作用: 实验室检查 CS 异常-恢复配对 (多表合并版, 保留中间持续记录)
   输入: raw.lbur / raw.lbhem / raw.lbpap
   输出: lab_cs_all (三表合并结果)
   说明: 保留原 lab_cs_count.sas 不变, 本文件为多表合并版本

   配对规则 (以 subjid+lbtest 为分组):
     1. 首次出现 CS=3 → 保存为异常记录
     2. 后续出现 CS=1 或 CS=2 (恢复正常) → 异常 + 恢复记录合并输出, 是否持续="结束"
     3. 后续仍为 CS=3 (持续异常) → 输出之前异常 (无恢复), 更新为当前异常, 是否持续="持续"
     4. 组结束仍无恢复 → 输出当前异常记录, 是否持续="持续"
     即: 每条 CS=3 都输出; 中间持续记录保留; 恢复条件为 CS=1 或 CS=2

   与 04 的区别: 04 忽略中间 '3' 只保留首次异常; 03 保留每条 '3' 记录
   ===================================================================== */

/* =====================================================================
   宏: lab_cs_count
   参数:
     indsn   : 输入数据集 (如 raw.lbur)
     outdsn  : 输出数据集名 (如 cs_lbur)
   说明: 表单名称从各数据集的 formname 字段获取, 赋值给输出字段 lbur
   ===================================================================== */
%macro lab_cs_count(indsn=, outdsn=);

    /* 0. 预处理: 从数据集 formname 字段获取表单名称 + 排序 */
    data _&outdsn._sorted;
        length lbur $200;
        set &indsn;
        lbur = formname;   /* 表单名称从各数据集 formname 字段获取 */
    run;

    proc sort data=_&outdsn._sorted;
        by subjid lbtest lbdat;
    run;

    /* 1. 状态机: 按 subjid+lbtest 分组, 匹配 CS异常('3')→恢复('1'或'2') */
    data &outdsn (keep=subjid visitnam lbur lbdat lbtest lborres
                        first_lbclsig lbcoval cs_ongoing
                        rec_visitnam rec_lbdat rec_lborres rec_lbclsig);
        /* 输出列顺序 + label (attrib 控制 PDV 中变量顺序) */
        attrib subjid        label="受试者"
               visitnam      label="访视阶段"
               lbur          label="表单名称"
               lbdat         label="检查日期"
               lbtest        label="检查项"
               lborres       label="检查结果"
               first_lbclsig length=$20  label="首次临床判定CS"
               lbcoval       label="临床意义"
               cs_ongoing    length=$20  label="是否持续"
               rec_visitnam  length=$200 label="恢复正常访视阶段"
               rec_lbdat     length=$200 label="恢复正常检查日期"
               rec_lborres   length=$200 label="恢复正常检查结果"
               rec_lbclsig   length=$20  label="恢复正常临床判定";
        /* 中间变量 (不输出, 但需要字符型避免 retain 默认数值型) */
        length first_subjid $20
               first_visitnam first_lbur first_lbtest first_lbdat first_lborres $200
               first_lbcoval $500;
        /* 临时变量: 保存当前记录原始值 (防止 output 覆盖 set 变量后丢失) */
        length _cur_subjid $20
               _cur_visitnam _cur_lbur _cur_lbtest _cur_lbdat _cur_lborres $200
               _cur_lbcoval $500
               _cur_lbclsig $20;
        set _&outdsn._sorted;
        by subjid lbtest;

        retain pending
               first_subjid first_visitnam first_lbur first_lbtest
               first_lbdat first_lborres first_lbclsig first_lbcoval
               rec_visitnam rec_lbdat rec_lborres rec_lbclsig;

        /* 保存当前记录原始值 (set 变量在 output 前会被覆盖, 需提前保存) */
        _cur_subjid   = subjid;
        _cur_visitnam = visitnam;
        _cur_lbur     = lbur;
        _cur_lbtest   = lbtest;
        _cur_lbdat    = lbdat;
        _cur_lborres  = lborres;
        _cur_lbclsig  = lbclsig;
        _cur_lbcoval  = lbcoval;

        /* 每个组合开始前初始化 */
        if first.lbtest then do;
            pending = 0;
            call missing(of first_:);
            call missing(of rec_:);
        end;

        /* ---- 状态机处理 ---- */
        if pending = 0 then do;
            /* 无未完成异常, 遇到 '3' 则开启新异常 */
            if lbclsig = '3' then do;
                pending = 1;
                first_subjid    = _cur_subjid;
                first_visitnam  = _cur_visitnam;
                first_lbur      = _cur_lbur;
                first_lbtest    = _cur_lbtest;
                first_lbdat     = _cur_lbdat;
                first_lborres   = _cur_lborres;
                first_lbclsig   = _cur_lbclsig;
                first_lbcoval   = _cur_lbcoval;
                call missing(rec_visitnam, rec_lbdat, rec_lborres, rec_lbclsig);
            end;
        end;
        else if pending = 1 then do;
            /* 已有未完成异常 */
            if lbclsig in ('1', '2') then do;
                /* 找到恢复 (CS=1 或 CS=2), 配对输出 */
                rec_visitnam  = _cur_visitnam;
                rec_lbdat     = _cur_lbdat;
                rec_lborres   = _cur_lborres;
                rec_lbclsig   = _cur_lbclsig;

                /* 组装输出: 异常信息 + 恢复信息 */
                subjid        = first_subjid;
                visitnam      = first_visitnam;
                lbur          = first_lbur;
                lbtest        = first_lbtest;
                lbdat         = first_lbdat;
                lborres       = first_lborres;
                lbcoval       = first_lbcoval;
                cs_ongoing    = '结束';   /* 有恢复数据 → 结束 */
                output;

                /* 清除状态, 准备下次异常 */
                pending = 0;
                call missing(of first_:);
                call missing(of rec_:);
            end;
            else if lbclsig = '3' then do;
                /* 之前异常未恢复, 又出现新异常 */
                /* 先输出之前的异常 (无恢复) */
                subjid        = first_subjid;
                visitnam      = first_visitnam;
                lbur          = first_lbur;
                lbtest        = first_lbtest;
                lbdat         = first_lbdat;
                lborres       = first_lborres;
                lbcoval       = first_lbcoval;
                cs_ongoing    = '持续';   /* 无恢复数据 → 持续 */
                output;

                /* 然后用当前记录更新异常信息 (用 _cur_ 而非被覆盖的 set 变量) */
                first_subjid    = _cur_subjid;
                first_visitnam  = _cur_visitnam;
                first_lbur      = _cur_lbur;
                first_lbtest    = _cur_lbtest;
                first_lbdat     = _cur_lbdat;
                first_lborres   = _cur_lborres;
                first_lbclsig   = _cur_lbclsig;
                first_lbcoval   = _cur_lbcoval;
                call missing(rec_visitnam, rec_lbdat, rec_lborres, rec_lbclsig);
                /* pending 保持为 1 */
            end;
            /* 其他判定值 (如 '4') 忽略, 继续等待 '1'/'2' 或 '3' */
        end;

        /* 组结束时, 若仍有未完成异常, 输出 (无恢复) */
        if last.lbtest and pending = 1 then do;
            subjid        = first_subjid;
            visitnam      = first_visitnam;
            lbur          = first_lbur;
            lbtest        = first_lbtest;
            lbdat         = first_lbdat;
            lborres       = first_lborres;
            lbcoval       = first_lbcoval;
            cs_ongoing    = '持续';   /* 无恢复数据 → 持续 */
            output;
        end;
    run;

    /* 2. 清理临时排序表 */
    proc datasets nolist lib=work;
        delete _&outdsn._sorted;
    quit;
%mend lab_cs_count;


/* =====================================================================
   字段诊断: 打印 3 个输入表的字段结构, 便于核对字段兼容性
   状态机依赖字段: subjid visitnam formname lbdat lbtest lborres lbclsig lbcoval
   (表单名称从 formname 字段获取, 赋值给输出字段 lbur)
   ===================================================================== */
proc contents data=raw.lbur  varnum; run;
proc contents data=raw.lbhem varnum; run;
proc contents data=raw.lbpap varnum; run;


/* =====================================================================
   调用: 对 3 个实验室检查表分别处理
   ===================================================================== */
%lab_cs_count(indsn=raw.lbur,  outdsn=cs_lbur);
%lab_cs_count(indsn=raw.lbhem, outdsn=cs_lbhem);
%lab_cs_count(indsn=raw.lbpap, outdsn=cs_lbpap);


/* =====================================================================
   合并三表结果
   ===================================================================== */
data lab_cs_all;
    set cs_lbur cs_lbhem cs_lbpap;
run;

/* 按受试者、表单名称、检查项、检查日期排序 */
proc sort data=lab_cs_all;
    by subjid lbur lbtest lbdat;
run;

/* 查看合并结果 */
proc print data=lab_cs_all label noobs;
run;
