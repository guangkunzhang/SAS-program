/* =====================================================================
   03_export.sas
   作用: 日期字段验证 + Excel 输出
   顺序: 第 3 步执行 (前置: 02_clean_check.sas)
   ===================================================================== */

/* =====================================================================
   第一部分: 日期字段验证
   检查每个 _final 表中清洗后日期字段:
     - TRUNCATED : 长度=1 (被截断, 如 "2")
     - INVALID   : 非空但 input(, yymmdd10.) 失败
     - OK        : 正常
   ===================================================================== */

/* ---------- 验证宏 ----------
   dsn        : 待验证的数据集
   field_list : 清洗后日期字段名, 空格分隔
*/
%macro check_dates(dsn=, field_list=);
    data _check_&dsn;
        set &dsn;
        length table $32 field $32 value $20 len 8 valid 8 issue $20;
        table = "&dsn";
        %let _i = 1;
        %do %while(%scan(&field_list, &_i) ne );
            %let _fld = %scan(&field_list, &_i);
            field = "&_fld";
            value = &_fld;
            len   = lengthc(value);
            valid = not missing(input(value, ?? yymmdd10.));
            if len = 1 then issue = 'TRUNCATED';
            else if not valid and value ne '' then issue = 'INVALID';
            else issue = 'OK';
            output;
            %let _i = %eval(&_i + 1);
        %end;
        keep table field value len valid issue;
    run;
%mend check_dates;

/* ---------- 1. 单域 _final 验证 ---------- */
%check_dates(dsn=cm_final,  field_list=cmstdat_clean cmendat_clean);
%check_dates(dsn=mh_final,  field_list=mhstdat_clean mhendat_clean);
%check_dates(dsn=ae_final,  field_list=aestdat_clean aeendat_clean);
%check_dates(dsn=cnm_final, field_list=cnmstdat_clean cnmendat_clean);

/* ---------- 2. 跨域 _final 验证 ---------- */
%check_dates(dsn=cm_mh_final,  field_list=stdat_c endat_c s_c e_c);
%check_dates(dsn=cm_ae_final,  field_list=stdat_c endat_c s_c e_c);
%check_dates(dsn=cnm_mh_final, field_list=stdat_c endat_c s_c e_c);
%check_dates(dsn=cnm_ae_final, field_list=stdat_c endat_c s_c e_c);

/* ---------- 3. 汇总验证结果 ---------- */
data date_validation;
    set _check_cm_final  _check_mh_final  _check_ae_final  _check_cnm_final
        _check_cm_mh_final _check_cm_ae_final _check_cnm_mh_final _check_cnm_ae_final;
run;

/* 只保留有问题的记录 */
proc sql;
    create table date_issues as
        select *
        from date_validation
        where issue ne 'OK'
        order by table, field;
quit;

/* 打印验证摘要到 log */
proc freq data=date_validation noprint;
    tables table * field * issue / out=date_summary(drop=percent);
run;

proc sort data=date_summary;
    by table field;
run;

%put ======== 日期字段验证摘要 ========;
proc print data=date_summary noobs label;
    by table;
    var field issue count;
    label field='字段' issue='状态' count='记录数';
run;
%put ======== 验证完成, 有问题记录见 date_issues 表 ========;


/* =====================================================================
   第二部分: Excel 输出
   ===================================================================== */
ods excel close;
ods excel file="D:\8.SAS\1.SAS\GSTHG141III01Data clean20260625\04output\DataClean Results20260630.xlsx"
    options(sheet_name="cm");

/* --- 单域结果 --- */
proc report data=cm_final;
    format num_start num_end yymmdd10.;
run;

ods excel options(sheet_name="mh");
proc report data=mh_final;
    format num_start num_end yymmdd10.;
run;

ods excel options(sheet_name="ae");
proc report data=ae_final;
    format num_start num_end yymmdd10.;
run;

ods excel options(sheet_name="cnm");
proc report data=cnm_final;
    format num_start num_end yymmdd10.;
run;

/* --- 跨域时序核查结果 --- */
ods excel options(sheet_name="cm_mh");
proc report data=cm_mh_final;
    format num_main_start num_main_end num_sub_start num_sub_end yymmdd10.;
run;

ods excel options(sheet_name="cm_ae");
proc report data=cm_ae_final;
    format num_main_start num_main_end num_sub_start num_sub_end yymmdd10.;
run;

ods excel options(sheet_name="cnm_mh");
proc report data=cnm_mh_final;
    format num_main_start num_main_end num_sub_start num_sub_end yymmdd10.;
run;

ods excel options(sheet_name="cnm_ae");
proc report data=cnm_ae_final;
    format num_main_start num_main_end num_sub_start num_sub_end yymmdd10.;
run;

/* --- 验证结果 --- */
ods excel options(sheet_name="date_validation");
proc report data=date_validation;
    format len 8.;
run;

ods excel options(sheet_name="date_issues");
proc report data=date_issues;
    format len 8.;
run;

ods excel close;

/* 清理临时验证表 */
proc datasets nolist lib=work memtype=data kill;
    save cm_final mh_final ae_final cnm_final
         cm_mh_final cm_ae_final cnm_mh_final cnm_ae_final
         date_validation date_issues date_summary;
quit;
