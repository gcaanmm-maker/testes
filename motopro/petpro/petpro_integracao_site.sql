-- ==============================================================================
-- PETPRO SaaS - INTEGRAÇÃO SITE / LOJA VIRTUAL <-> SISTEMA ERP
-- Execute este script no SQL Editor do projeto Supabase (jyvpxoeunpukgsrnahno)
-- ==============================================================================

-- 1. TABELA DE PEDIDOS VINDOS DO SITE (CARRINHO -> WHATSAPP -> IMPORTAÇÃO NO PDV)
CREATE TABLE IF NOT EXISTS public.pedidos_site (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    oficina_id UUID NOT NULL REFERENCES public.oficinas(id) ON DELETE CASCADE,
    codigo TEXT NOT NULL,
    cliente_nome TEXT NOT NULL,
    entrega TEXT,
    endereco TEXT,
    forma_pagamento TEXT,
    itens JSONB NOT NULL DEFAULT '[]'::jsonb,
    total NUMERIC(12,2) NOT NULL DEFAULT 0,
    status TEXT NOT NULL DEFAULT 'Pendente', -- 'Pendente' | 'Importado'
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT pedidos_site_oficina_codigo_unique UNIQUE (oficina_id, codigo)
);

ALTER TABLE public.pedidos_site ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "pedidos_site_all" ON public.pedidos_site;
CREATE POLICY "pedidos_site_all" ON public.pedidos_site
FOR ALL TO authenticated
USING (oficina_id = public.minha_oficina_id())
WITH CHECK (oficina_id = public.minha_oficina_id());

-- 2. RPC PÚBLICA: CARREGAR CATÁLOGO (LOJA + PRODUTOS + SERVIÇOS) SEM ABRIR RLS
CREATE OR REPLACE FUNCTION public.carregar_catalogo_publico(p_oficina_id UUID DEFAULT NULL)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_oficina_id UUID;
    v_loja JSONB;
    v_produtos JSONB;
    v_servicos JSONB;
BEGIN
    IF p_oficina_id IS NOT NULL THEN
        v_oficina_id := p_oficina_id;
    ELSE
        SELECT id INTO v_oficina_id FROM public.oficinas ORDER BY created_at ASC LIMIT 1;
    END IF;

    IF v_oficina_id IS NULL THEN
        RETURN jsonb_build_object('erro', 'Nenhuma loja cadastrada ainda.');
    END IF;

    SELECT jsonb_build_object(
        'id', o.id,
        'nome_fantasia', o.nome_fantasia,
        'logo_url', o.logo_url,
        'whatsapp', o.whatsapp,
        'endereco', o.endereco,
        'cidade', o.cidade
    )
    INTO v_loja
    FROM public.oficinas o
    WHERE o.id = v_oficina_id;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', e.id,
        'nome', e.descricao,
        'categoria', COALESCE(e.categoria, 'Geral'),
        'principio_ativo', COALESCE(e.principio_ativo, ''),
        'faixa_peso', COALESCE(e.faixa_peso, ''),
        'preco', COALESCE(e.preco_venda, 0),
        'qtd', COALESCE(e.qtd, 0),
        'foto_url', COALESCE(e.foto_url, '')
    ) ORDER BY e.descricao), '[]'::jsonb)
    INTO v_produtos
    FROM public.estoque e
    WHERE e.oficina_id = v_oficina_id AND e.qtd > 0;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', s.id,
        'nome', s.descricao,
        'valor', COALESCE(s.valor, 0)
    ) ORDER BY s.descricao), '[]'::jsonb)
    INTO v_servicos
    FROM public.servicos s
    WHERE s.oficina_id = v_oficina_id;

    RETURN jsonb_build_object(
        'loja', v_loja,
        'produtos', v_produtos,
        'servicos', v_servicos
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.carregar_catalogo_publico(UUID) TO anon, authenticated;

-- 3. RPC PÚBLICA: SALVAR PEDIDO DO SITE E GERAR CÓDIGO ÚNICO (EX: PET-4821)
CREATE OR REPLACE FUNCTION public.criar_pedido_site(
    p_oficina_id UUID,
    p_cliente_nome TEXT,
    p_entrega TEXT,
    p_endereco TEXT,
    p_forma_pagamento TEXT,
    p_itens JSONB,
    p_total NUMERIC
)
RETURNS TEXT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_codigo TEXT;
    v_tentativas INT := 0;
BEGIN
    LOOP
        v_tentativas := v_tentativas + 1;
        v_codigo := 'PET-' || LPAD((FLOOR(RANDOM() * 9000) + 1000)::TEXT, 4, '0');
        EXIT WHEN NOT EXISTS (
            SELECT 1 FROM public.pedidos_site
            WHERE oficina_id = p_oficina_id AND codigo = v_codigo
        ) OR v_tentativas > 20;
    END LOOP;

    INSERT INTO public.pedidos_site (
        oficina_id, codigo, cliente_nome, entrega, endereco, forma_pagamento, itens, total, status
    ) VALUES (
        p_oficina_id, v_codigo, p_cliente_nome, p_entrega, p_endereco, p_forma_pagamento, p_itens, p_total, 'Pendente'
    );

    RETURN v_codigo;
END;
$$;

GRANT EXECUTE ON FUNCTION public.criar_pedido_site(UUID, TEXT, TEXT, TEXT, TEXT, JSONB, NUMERIC) TO anon, authenticated;
