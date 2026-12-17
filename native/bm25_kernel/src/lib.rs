//! Optional scoring kernel. Tokenization, IDF, visibility and cache ownership stay in Python.
use pyo3::exceptions::PyValueError;
use pyo3::prelude::*;
use std::collections::HashMap;

#[pyclass(frozen)]
struct BM25Kernel {
    postings: HashMap<String, Vec<(usize, f64)>>,
    idf: HashMap<String, f64>,
    normalization: Vec<f64>,
    k1_plus_one: f64,
}

#[pymethods]
impl BM25Kernel {
    #[new]
    fn new(
        documents: Vec<Vec<String>>,
        idf: HashMap<String, f64>,
        lengths: Vec<usize>,
        average_length: f64,
        k1: f64,
        b: f64,
    ) -> PyResult<Self> {
        if documents.len() != lengths.len()
            || !average_length.is_finite()
            || average_length <= 0.0
            || !k1.is_finite()
            || k1 <= 0.0
            || !b.is_finite()
            || !(0.0..=1.0).contains(&b)
            || idf.values().any(|v| !v.is_finite())
        {
            return Err(PyValueError::new_err("unsupported BM25 input"));
        }
        let mut postings: HashMap<String, Vec<(usize, f64)>> = HashMap::new();
        for (index, document) in documents.into_iter().enumerate() {
            if document.len() != lengths[index] {
                return Err(PyValueError::new_err("document length mismatch"));
            }
            let mut counts = HashMap::<String, usize>::new();
            for token in document {
                *counts.entry(token).or_insert(0) += 1;
            }
            for (token, frequency) in counts {
                postings
                    .entry(token)
                    .or_default()
                    .push((index, frequency as f64));
            }
        }
        let normalization = lengths
            .into_iter()
            .map(|n| k1 * (1.0 - b + b * n as f64 / average_length))
            .collect();
        Ok(Self {
            postings,
            idf,
            normalization,
            k1_plus_one: k1 + 1.0,
        })
    }

    fn candidates(&self, py: Python<'_>, query: Vec<String>) -> Vec<(usize, f64)> {
        py.detach(|| {
            let mut scores = vec![0.0; self.normalization.len()];
            let mut matched = vec![false; scores.len()];
            for token in &query {
                if let Some(postings) = self.postings.get(token) {
                    let idf = self.idf.get(token).copied().unwrap_or(0.0);
                    for &(index, frequency) in postings {
                        matched[index] = true;
                        // Keep the original NumPy evaluation order, including repeated query tokens.
                        scores[index] += idf
                            * (frequency * self.k1_plus_one
                                / (frequency + self.normalization[index]));
                    }
                }
            }
            let mut result: Vec<_> = scores
                .into_iter()
                .enumerate()
                .filter(|(index, _)| matched[*index])
                .collect();
            // A zero/negative IDF remains a hit; equal scores retain original document order.
            result.sort_by(|left, right| right.1.total_cmp(&left.1).then(left.0.cmp(&right.0)));
            result
        })
    }
}

#[pymodule]
fn _ambrace_bm25(module: &Bound<'_, PyModule>) -> PyResult<()> {
    module.add_class::<BM25Kernel>()
}
