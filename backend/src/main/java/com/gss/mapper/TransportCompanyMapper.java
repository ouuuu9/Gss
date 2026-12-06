package com.gss.mapper;

import com.gss.entity.TransportCompany;
import com.baomidou.mybatisplus.core.mapper.BaseMapper;
import org.apache.ibatis.annotations.Param;

import java.util.List;

/**
 * 运输公司 Mapper
 */
public interface TransportCompanyMapper extends BaseMapper<TransportCompany> {

    /** 查询全部公司（下拉选择用） */
    List<TransportCompany> selectAll();

    /** 按ID查询 */

    /** 分页查询 */
    List<TransportCompany> selectPage(@Param("name") String name,
                                      @Param("code") String code,
                                      @Param("offset") int offset,
                                      @Param("size") int size);

    /** 分页统计 */
    Long countPage(@Param("name") String name, @Param("code") String code);

    /** 新增 */

    /** 修改 */

    /** 删除 */

    /** 检查该公司是否仍有司机/拖车/用户/单证/费用引用 */
    int hasRelatedRecords(@Param("companyId") Long companyId);
}
