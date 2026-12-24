//! A sequential acceptance run. Only the public test fixture is displayed on
//! stdout. Never print configuration, keys, network errors or raw SSE frames.
use dsime::{EngineHandle, Session};
use std::{
    process::ExitCode,
    sync::mpsc::channel,
    time::{Duration, Instant},
};

fn main() -> ExitCode {
    match run() {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::from(1),
        Err(e) => {
            eprintln!("{e}");
            ExitCode::from(2)
        }
    }
}

fn run() -> Result<bool, &'static str> {
    let key = std::env::var("DEEPSEEK_API_KEY").map_err(|_| "需要 DEEPSEEK_API_KEY")?;
    if key.trim().is_empty() {
        return Err("密钥为空");
    }
    let engine = EngineHandle::new(None).map_err(|_| "初始化失败")?;
    engine.engine().set_api_key(&key);
    drop(key);
    let session = Session::new(engine.engine_arc());
    session.set_languages("zh-Hans", "en");
    let mut times = Vec::new();
    let mut corrected = 0;
    let mut guardrails = true;
    println!("序号\t完整毫秒\t首段毫秒\t第一行\t英文");
    for (i, row) in include_str!("../../tests/appendix-b.tsv")
        .lines()
        .enumerate()
    {
        let mut fields = row.split('\t');
        let text = fields.next().ok_or("样本缺少文字")?;
        let reading = fields.next().ok_or("样本缺少读音")?;
        let expected = fields.next();
        if !session.set_source(text, reading) {
            return Err("样本过长");
        }
        let (tx, rx) = channel();
        let (first_tx, first_rx) = std::sync::mpsc::sync_channel(1);
        let start = Instant::now();
        let id = session.convert_stream(
            move |_, _| {
                let _ = first_tx.try_send(start.elapsed());
            },
            move |r| {
                let _ = tx.send((r, start.elapsed()));
            },
        );
        let (r, time) = rx
            .recv_timeout(Duration::from_secs(10))
            .map_err(|_| "请求未结束")?;
        if r.request_id != id {
            return Err("请求编号不匹配");
        }
        let n = i + 1;
        if r.status != 0 {
            eprintln!("第 {n} 句未完成，{} ms，{}", time.as_millis(), r.text);
            if r.status == 2 || r.status == 5 {
                return Err("请检查服务设置");
            }
            continue;
        }
        let (a, b) = r.text.split_once('\n').ok_or("返回格式无效")?;
        let first = first_rx
            .try_recv()
            .map(|d| d.as_millis().to_string())
            .unwrap_or_else(|_| "-".into());
        println!("{n}\t{}\t{first}\t{a}\t{b}", time.as_millis());
        if let Some(expected) = expected {
            if a.trim_end_matches(['。', '！', '？', '.', '!', '?']) == expected {
                corrected += 1;
            }
        }
        if n == 20 {
            guardrails = a.contains("2.3") && b.contains("2.3");
        }
        times.push(time);
    }
    session.reset();
    println!("完成 {}/20，同音纠正 {corrected}/3", times.len());
    if times.len() != 20 {
        return Err("样本未全部成功，不计算通过率");
    }
    times.sort_unstable();
    let median = (times[9] + times[10]) / 2;
    let p90 = times[17];
    println!(
        "完整译文中位数 {:.1} ms，P90 {:.1} ms",
        median.as_secs_f64() * 1000.0,
        p90.as_secs_f64() * 1000.0
    );
    println!("请人工评估英文自然度并检查第 19、20 句。");
    Ok(corrected == 3
        && guardrails
        && median <= Duration::from_secs(1)
        && p90 <= Duration::from_secs(2))
}
