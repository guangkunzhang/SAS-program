/* =====================================================================
   01_setup.sas
   作用: 环境配置 + 公共宏定义
   对应原: setup.sas + 公共宏库
   顺序: 第 1 步执行
   ===================================================================== */

/* ---------- 环境配置 ---------- */
dm 'log; clear;';
dm 'output; clear;';
proc datasets nolist lib=work memtype=data kill;
quit;

options nofmterr;
libname raw "D:\8.SAS\1.SAS\GSTHG141III01Data clean20260625\01dataset";


/* =====================================================================
   宏 1: 单域日期清洗 + 重复/冲突标记
   对应原 mh&cm&ae&cnm recod dup.sas 中 CM/AE/MH/CNM 四块平行逻辑
   输入:  &indsn (已 rename 后的 work 数据集)
   输出:  &prefix._final
          含 ongoing_count / multiple_ongoing_flag_gt2 / time_conflict_flag
   ===================================================================== */
%macro clean_and_flag(prefix=, indsn=, sepvar=, termvar=,
                      stdatvar=, endatvar=, ongovar=, ongoval='1',
                      extra_keep=);      /* 额外保留字段, 空格分隔, 如 CMDose CMPL_TXT */

    /* --- 1.1 日期清洗预处理 --- */
    data &prefix._prep;
        length &stdatvar._clean &endatvar._clean $20;
        retain subjid &sepvar &termvar
               &stdatvar &stdatvar._clean
               &endatvar &endatvar._clean
               &ongovar
               num_start num_end ongoing_num
               &extra_keep;
        set &indsn;

        /* 开始日期: 全 UK -> 缺失; 部分 UK -> 日UK转01, 月UK转01 */
        if missing(&stdatvar) then &stdatvar._clean = '';
        else if &stdatvar = 'UK-UK-UK' then &stdatvar._clean = '';
        else if index(&stdatvar, 'UK') > 0 then do;
            &stdatvar._clean = tranwrd(&stdatvar, '-UK', '-01');
            &stdatvar._clean = tranwrd(&stdatvar._clean, 'UK-', '01-');
            if index(&stdatvar._clean, 'UK') then &stdatvar._clean = '';
        end;
        else &stdatvar._clean = &stdatvar;

        /* 结束日期: 全 UK -> 缺失; 部分 UK -> 月UK转12, 日UK转28
           注意: 必须先处理月份(UK-), 再处理日(-UK), 否则 -UK 会同时匹配月和日 */
        if missing(&endatvar) then &endatvar._clean = '';
        else if &endatvar = 'UK-UK-UK' then &endatvar._clean = '';
        else if index(&endatvar, 'UK') > 0 then do;
            &endatvar._clean = tranwrd(&endatvar, 'UK-', '12-');
            &endatvar._clean = tranwrd(&endatvar._clean, '-UK', '-28');
            if index(&endatvar._clean, 'UK') then &endatvar._clean = '';
        end;
        else &endatvar._clean = &endatvar;

        /* 转数值日期 + 持续标记 */
        num_start   = input(&stdatvar._clean, yymmdd10.);
        num_end     = input(&endatvar._clean, yymmdd10.);
        ongoing_num = (&ongovar = &ongoval);

        keep subjid &sepvar &termvar
             &stdatvar &stdatvar._clean            /* 开始日期: 原始 + 清洗后 */
             &endatvar &endatvar._clean            /* 结束日期: 原始 + 清洗后 */
             &ongovar
             num_start num_end ongoing_num
             &extra_keep;
    run;

    /* --- 1.2 重复标记 + 时间重叠冲突标记 --- */
    proc sql;
        create table &prefix._final as
            select a.*,
                   b.ongoing_count,
                   case when b.ongoing_count > 2 then 1 else 0 end
                       as multiple_ongoing_flag_gt2,
                   case when exists (
                       select 1 from &prefix._prep c
                       where a.subjid = c.subjid
                         and a.&termvar = c.&termvar
                         and a.&sepvar ne c.&sepvar
                         and ((a.num_start <= c.num_end or c.ongoing_num = 1)
                          and (c.num_start <= a.num_end or a.ongoing_num = 1))
                   ) then 1 else 0 end as time_conflict_flag
            from &prefix._prep a
            left join (
                select subjid, &termvar, count(*) as ongoing_count
                from &prefix._prep
                where ongoing_num = 1
                group by subjid, &termvar
            ) b
              on a.subjid = b.subjid
             and a.&termvar = b.&termvar;
    quit;
%mend clean_and_flag;


/* =====================================================================
   宏 2: 跨域时序核查
   对应原 cm&cnm_mh&ae.sas 中 cmmh / cmae / cnmmh / cnmae 四段平行逻辑
   输入:  &maindsn (主表, 如 cm)  &subdsn (从表, 如 mh)
   输出:  &main_prefix._&sub_prefix._final
   FIX-1: 原 cmae_expand / cnmae_expand 漏 keep term, 导致 SQL 报错
   FIX-2: 原 cmmh 数据步漏 drop 临时变量
   FIX-3: all_<sub> 为空时原逻辑丢弃记录, 改为仍 output 一行
   ===================================================================== */
%macro cross_check(main_prefix=, sub_prefix=,
                   maindsn=, subdsn=,
                   mainsep=, subsep=,
                   mainlinkvar=,           /* 主表中存从表序号的字段, 如 cmmhsep */
                   mainstdat=, mainendat=, mainongo=,
                   substdat=,  subendat=,  subongo=,
                   sub_pattern=,           /* 如 /MH\d+/ */
                   sub_extra_keep=);       /* 从表额外保留字段, 空格分隔, 如 mhcmyn mhcnmyn */

    /* 生成 b. 前缀的逗号分隔列表, 用于 SQL select (配对级保留从表字段) */
    %let sub_extra_select = ;
    %let _i = 1;
    %do %while(%scan(&sub_extra_keep, &_i) ne );
        %let _v = %scan(&sub_extra_keep, &_i);
        %if &_i = 1 %then %let sub_extra_select = b.&_v;
        %else %let sub_extra_select = &sub_extra_select, b.&_v;
        %let _i = %eval(&_i + 1);
    %end;

    /* --- 2.1 主表: 正则抽取所有从表序号, 拼成 all_<sub> --- */
    data &main_prefix._&sub_prefix._link;
        set &maindsn;
        length all_&sub_prefix $200;
        retain pattern;
        if _n_ = 1 then pattern = prxparse("&sub_pattern");
        call missing(all_&sub_prefix);
        start = 1;
        stop  = length(&mainlinkvar);
        do while (start <= stop);
            call prxnext(pattern, start, stop, &mainlinkvar, position, length);
            if position = 0 then leave;
            found = substr(&mainlinkvar, position, length);
            if all_&sub_prefix = '' then all_&sub_prefix = found;
            else all_&sub_prefix = catx('、', all_&sub_prefix, found);
            start = position + length;
        end;
        keep subjid &mainsep &main_prefix.term
             &mainstdat &mainendat &mainongo all_&sub_prefix;
        drop pattern start stop position length found;   /* FIX-2 */
    run;

    /* --- 2.2 主表: 日期清洗 + 拆分多关联 --- */
    data &main_prefix._&sub_prefix._expand;
        length &sub_prefix.seq $20 stdat_c endat_c $20;   /* length 必须在 set 前 */
        set &main_prefix._&sub_prefix._link;

        /* 主表开始日期清洗 */
        if missing(&mainstdat) then stdat_c = '';
        else if &mainstdat = 'UK-UK-UK' then stdat_c = '';
        else if index(&mainstdat, 'UK') > 0 then do;
            stdat_c = tranwrd(&mainstdat, '-UK', '-01');
            stdat_c = tranwrd(stdat_c, 'UK-', '01-');
            if index(stdat_c, 'UK') then stdat_c = '';
        end;
        else stdat_c = &mainstdat;

        /* 主表结束日期清洗 (先月UK-转12, 再日-Uk转28) */
        if missing(&mainendat) then endat_c = '';
        else if &mainendat = 'UK-UK-UK' then endat_c = '';
        else if index(&mainendat, 'UK') > 0 then do;
            endat_c = tranwrd(&mainendat, 'UK-', '12-');
            endat_c = tranwrd(endat_c, '-UK', '-28');
            if index(endat_c, 'UK') then endat_c = '';
        end;
        else endat_c = &mainendat;

        /* FIX-3: 拆分; 无关联时也 output 一行, &sub_prefix.seq 置空 */
        n_items = countw(all_&sub_prefix, '、');
        if n_items = 0 then do;
            &sub_prefix.seq = '';
            output;
        end;
        else do i = 1 to n_items;
            &sub_prefix.seq = scan(all_&sub_prefix, i, '、');
            output;
        end;

        keep subjid &mainsep &main_prefix.term            /* FIX-1 */
             &mainstdat &mainendat &mainongo              /* 主表清洗前 */
             stdat_c endat_c &sub_prefix.seq;             /* 主表清洗后 */
    run;

    /* --- 2.3 从表: 日期清洗 + 数值化 --- */
    data &sub_prefix._for_&main_prefix;
        length s_c e_c $20;                               /* length 必须在 set 前 */
        set &subdsn;
        if missing(&substdat) then s_c = '';
        else if &substdat = 'UK-UK-UK' then s_c = '';
        else if index(&substdat, 'UK') > 0 then do;
            s_c = tranwrd(&substdat, '-UK', '-01');
            s_c = tranwrd(s_c, 'UK-', '01-');
            if index(s_c, 'UK') then s_c = '';
        end;
        else s_c = &substdat;

        if missing(&subendat) then e_c = '';
        else if &subendat = 'UK-UK-UK' then e_c = '';
        else if index(&subendat, 'UK') > 0 then do;
            e_c = tranwrd(&subendat, 'UK-', '12-');
            e_c = tranwrd(e_c, '-UK', '-28');
            if index(e_c, 'UK') then e_c = '';
        end;
        else e_c = &subendat;

        num_sub_start = input(s_c, yymmdd10.);
        num_sub_end   = input(e_c, yymmdd10.);
        sub_ongoing   = (&subongo = '1' or missing(e_c));   /* 用清洗后判断: UK-UK-UK 应视为缺失 */
        keep subjid &subsep &substdat &subendat s_c e_c
             num_sub_start num_sub_end sub_ongoing &sub_extra_keep;
    run;

    /* --- 2.4 配对 + 三项时序核查 --- */
    proc sql;
        create table &main_prefix._&sub_prefix._pairs as
            select a.*,
                   b.num_sub_start, b.num_sub_end, b.sub_ongoing,
                   b.&substdat, b.&subendat, b.s_c, b.e_c    /* 从表清洗前后 */
                   %if %length(&sub_extra_select) %then , &sub_extra_select;
                   ,
                   input(a.stdat_c, yymmdd10.) as num_main_start,
                   input(a.endat_c, yymmdd10.) as num_main_end,
                   case when (a.&mainongo = '1' or missing(a.endat_c))
                        then 1 else 0 end as main_ongoing
            from &main_prefix._&sub_prefix._expand a
            left join &sub_prefix._for_&main_prefix b
              on a.subjid = b.subjid
             and a.&sub_prefix.seq = b.&subsep;
    quit;

    data &main_prefix._&sub_prefix._flagged;
        set &main_prefix._&sub_prefix._pairs;
        pair_flag1 = 0;   /* 从表开始 > 主表开始 */
        pair_flag2 = 0;   /* 从表已结束但主表未结束 */
        pair_flag3 = 0;   /* 主表开始 > 从表结束 */

        if not missing(num_sub_start) and not missing(num_main_start)
           and num_sub_start > num_main_start then pair_flag1 = 1;

        if not sub_ongoing and not missing(num_sub_end) then do;
            if main_ongoing or (not missing(num_main_end)
               and num_main_end > num_sub_end) then pair_flag2 = 1;
        end;

        if not missing(num_main_start) and not sub_ongoing
           and not missing(num_sub_end)
           and num_main_start > num_sub_end then pair_flag3 = 1;
    run;

    /* --- 2.5 配对级别 _final (不聚合, 每个 CM-MH 配对一行) ---
       每行含: 主表字段 + 从表序号 + 从表额外字段 + 3 个配对级 flag
    */
    data &main_prefix._&sub_prefix._final;
        retain subjid &mainsep &main_prefix.term
               &mainstdat stdat_c                            /* 主表开始: 原始 + 清洗后 */
               &mainendat endat_c                            /* 主表结束: 原始 + 清洗后 */
               &mainongo
               &sub_prefix.seq
               &substdat s_c                                 /* 从表开始: 原始 + 清洗后 */
               &subendat e_c                                 /* 从表结束: 原始 + 清洗后 */
               &sub_extra_keep
               num_main_start num_main_end main_ongoing
               num_sub_start num_sub_end sub_ongoing
               pair_flag1 pair_flag2 pair_flag3;
        set &main_prefix._&sub_prefix._flagged;
        rename pair_flag1 = flag_&sub_prefix._start_after_&main_prefix._start
               pair_flag2 = flag_&sub_prefix._end_but_&main_prefix._ongoing
               pair_flag3 = flag_&main_prefix._start_after_&sub_prefix._end;
        keep subjid &mainsep &main_prefix.term
             &mainstdat stdat_c
             &mainendat endat_c
             &mainongo
             &sub_prefix.seq
             &substdat s_c
             &subendat e_c
             &sub_extra_keep
             num_main_start num_main_end main_ongoing
             num_sub_start num_sub_end sub_ongoing
             pair_flag1 pair_flag2 pair_flag3;
    run;
%mend cross_check;
